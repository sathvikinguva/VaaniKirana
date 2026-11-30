-- Trusted RPCs. Executable ONLY by service_role (the FastAPI backend), which passes
-- the actor ID taken from a JWT it has already verified. Each function re-checks
-- authorization and invariants in the database as a second line of defence.

-- ---------------------------------------------------------------------------
-- Atomic multi-store checkout with idempotency.
-- p_orders: [{"store_id": uuid, "items": [{"product_snapshot_id", "product_name",
--             "quantity", "unit", "unit_price" (nullable)}]}]
-- ---------------------------------------------------------------------------
create or replace function public.create_checkout(
  p_customer_id uuid, p_idempotency_key text, p_orders jsonb
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_session_id uuid;
  v_existing   uuid;
  v_order      jsonb;
  v_item       jsonb;
  v_order_id   uuid;
  v_store_id   uuid;
  v_qty        numeric;
  v_price      numeric;
  v_subtotal   numeric;
  v_total      numeric := 0;
  v_uncertain  boolean;
  v_stores     uuid[] := '{}';
begin
  if not exists (select 1 from public.profiles where id = p_customer_id and role = 'customer') then
    raise exception 'customer profile required' using errcode = '42501';
  end if;

  select id into v_existing from public.checkout_sessions
   where customer_id = p_customer_id and idempotency_key = p_idempotency_key;
  if v_existing is not null then
    return jsonb_build_object('checkout_session_id', v_existing, 'replayed', true);
  end if;

  if jsonb_typeof(p_orders) <> 'array' or jsonb_array_length(p_orders) = 0 then
    raise exception 'checkout must contain at least one store order' using errcode = '22023';
  end if;

  insert into public.checkout_sessions (customer_id, total_amount, idempotency_key)
  values (p_customer_id, 0, p_idempotency_key)
  returning id into v_session_id;

  for v_order in select * from jsonb_array_elements(p_orders) loop
    v_store_id := (v_order ->> 'store_id')::uuid;
    if v_store_id = any (v_stores) then
      raise exception 'duplicate store in checkout' using errcode = '22023';
    end if;
    v_stores := v_stores || v_store_id;
    if not exists (select 1 from public.stores where id = v_store_id and is_active) then
      raise exception 'store % is not available', v_store_id using errcode = '22023';
    end if;
    if jsonb_typeof(v_order -> 'items') <> 'array' or jsonb_array_length(v_order -> 'items') = 0 then
      raise exception 'store order must contain items' using errcode = '22023';
    end if;

    insert into public.orders (checkout_session_id, store_id, customer_id, subtotal)
    values (v_session_id, v_store_id, p_customer_id, 0)
    returning id into v_order_id;

    v_subtotal := 0;
    v_uncertain := false;
    for v_item in select * from jsonb_array_elements(v_order -> 'items') loop
      v_qty := (v_item ->> 'quantity')::numeric;
      v_price := nullif(v_item ->> 'unit_price', '')::numeric;
      if v_qty is null or v_qty <= 0 then
        raise exception 'invalid quantity' using errcode = '22023';
      end if;
      insert into public.order_items
        (order_id, product_snapshot_id, product_name, quantity, unit, unit_price, line_total, price_uncertain)
      values (
        v_order_id, v_item ->> 'product_snapshot_id', v_item ->> 'product_name', v_qty, v_item ->> 'unit',
        v_price, case when v_price is null then null else round(v_qty * v_price, 2) end, v_price is null
      );
      if v_price is null then
        v_uncertain := true;
      else
        v_subtotal := v_subtotal + round(v_qty * v_price, 2);
      end if;
    end loop;

    update public.orders set subtotal = v_subtotal, has_uncertain_prices = v_uncertain where id = v_order_id;
    insert into public.order_status_history (order_id, old_status, new_status, changed_by)
    values (v_order_id, null, 'PLACED', p_customer_id);
    v_total := v_total + v_subtotal;
  end loop;

  update public.checkout_sessions set total_amount = v_total where id = v_session_id;
  return jsonb_build_object('checkout_session_id', v_session_id, 'replayed', false);
exception
  when unique_violation then
    -- Concurrent duplicate request with the same idempotency key: return the winner.
    select id into v_existing from public.checkout_sessions
     where customer_id = p_customer_id and idempotency_key = p_idempotency_key;
    if v_existing is null then raise; end if;
    return jsonb_build_object('checkout_session_id', v_existing, 'replayed', true);
end $$;

-- ---------------------------------------------------------------------------
-- Order status transition (store-authorised shopkeeper only).
-- ---------------------------------------------------------------------------
create or replace function public.update_order_status(
  p_order_id uuid, p_actor uuid, p_new_status text
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_order public.orders%rowtype;
  v_allowed text[];
begin
  select * into v_order from public.orders where id = p_order_id for update;
  if not found then
    raise exception 'order not found' using errcode = 'P0002';
  end if;

  if not exists (
    select 1 from public.store_memberships m join public.profiles p on p.id = m.user_id
     where m.store_id = v_order.store_id and m.user_id = p_actor
       and m.status = 'APPROVED' and p.role = 'shopkeeper'
  ) then
    raise exception 'not authorised for this store' using errcode = '42501';
  end if;

  v_allowed := case v_order.status
    when 'PLACED'    then array['ACCEPTED', 'REJECTED']
    when 'ACCEPTED'  then array['PREPARING', 'REJECTED']
    when 'PREPARING' then array['READY']
    when 'READY'     then array['COMPLETED']
    else array[]::text[]
  end;
  if not (p_new_status = any (v_allowed)) then
    raise exception 'invalid transition % -> %', v_order.status, p_new_status using errcode = '22023';
  end if;

  update public.orders set status = p_new_status where id = p_order_id;
  insert into public.order_status_history (order_id, old_status, new_status, changed_by)
  values (p_order_id, v_order.status, p_new_status, p_actor);
  insert into public.audit_logs (user_id, store_id, operation_type, entity_reference, result, details)
  values (p_actor, v_order.store_id, 'ORDER_STATUS_CHANGE', p_order_id::text, 'SUCCESS',
          jsonb_build_object('from', v_order.status, 'to', p_new_status));

  return jsonb_build_object('order_id', p_order_id, 'old_status', v_order.status, 'new_status', p_new_status);
end $$;

-- ---------------------------------------------------------------------------
-- Store membership request (shopkeeper) and review (admin).
-- ---------------------------------------------------------------------------
create or replace function public.request_store_membership(p_user uuid, p_store uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_row public.store_memberships%rowtype;
begin
  if not exists (select 1 from public.profiles where id = p_user and role = 'shopkeeper') then
    raise exception 'only shopkeepers can request store membership' using errcode = '42501';
  end if;
  if not exists (select 1 from public.stores where id = p_store and is_active) then
    raise exception 'store not found' using errcode = 'P0002';
  end if;

  insert into public.store_memberships (store_id, user_id, status)
  values (p_store, p_user, 'PENDING')
  on conflict (store_id, user_id) do update
     set status = 'PENDING', requested_at = now(), approved_at = null, approved_by = null
   where public.store_memberships.status = 'REJECTED'
  returning * into v_row;

  if v_row.id is null then
    select * into v_row from public.store_memberships where store_id = p_store and user_id = p_user;
  end if;
  return to_jsonb(v_row);
end $$;

create or replace function public.review_store_membership(
  p_admin uuid, p_membership_id uuid, p_approve boolean
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_row public.store_memberships%rowtype;
begin
  if not exists (select 1 from public.profiles where id = p_admin and role = 'admin') then
    raise exception 'admin role required' using errcode = '42501';
  end if;
  select * into v_row from public.store_memberships where id = p_membership_id for update;
  if not found then
    raise exception 'membership not found' using errcode = 'P0002';
  end if;
  if v_row.user_id = p_admin then
    raise exception 'cannot review your own membership' using errcode = '42501';
  end if;
  if v_row.status <> 'PENDING' then
    raise exception 'membership already reviewed' using errcode = '22023';
  end if;

  update public.store_memberships
     set status = case when p_approve then 'APPROVED' else 'REJECTED' end,
         approved_at = now(), approved_by = p_admin
   where id = p_membership_id
  returning * into v_row;

  insert into public.audit_logs (user_id, store_id, operation_type, entity_reference, result, details)
  values (p_admin, v_row.store_id, 'MEMBERSHIP_REVIEW', v_row.id::text, 'SUCCESS',
          jsonb_build_object('status', v_row.status, 'member', v_row.user_id));
  return to_jsonb(v_row);
end $$;

-- Lock down execution to the backend only.
revoke all on function public.create_checkout(uuid, text, jsonb) from public, anon, authenticated;
revoke all on function public.update_order_status(uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.request_store_membership(uuid, uuid) from public, anon, authenticated;
revoke all on function public.review_store_membership(uuid, uuid, boolean) from public, anon, authenticated;
grant execute on function public.create_checkout(uuid, text, jsonb) to service_role;
grant execute on function public.update_order_status(uuid, uuid, text) to service_role;
grant execute on function public.request_store_membership(uuid, uuid) to service_role;
grant execute on function public.review_store_membership(uuid, uuid, boolean) to service_role;

revoke all on function public.handle_new_user() from public, anon, authenticated;
