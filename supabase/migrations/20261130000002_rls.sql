-- Row Level Security. Clients (anon/authenticated) get READ access to their own rows only.
-- All writes go through the FastAPI backend, which uses trusted RPCs below with the
-- service-role key after independently verifying the caller's JWT.

alter table public.profiles             enable row level security;
alter table public.stores               enable row level security;
alter table public.store_memberships    enable row level security;
alter table public.checkout_sessions    enable row level security;
alter table public.orders               enable row level security;
alter table public.order_items          enable row level security;
alter table public.order_status_history enable row level security;
alter table public.pending_operations   enable row level security;
alter table public.audit_logs           enable row level security;

-- Helper predicates (security definer so they can read memberships under RLS).
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles where id = auth.uid() and role = 'admin');
$$;

create or replace function public.is_store_member(p_store_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.store_memberships m
    join public.profiles p on p.id = m.user_id
    where m.store_id = p_store_id and m.user_id = auth.uid()
      and m.status = 'APPROVED' and p.role = 'shopkeeper'
  );
$$;

-- Revoke broad table privileges; grant only SELECT to authenticated users.
revoke all on public.profiles, public.stores, public.store_memberships, public.checkout_sessions,
  public.orders, public.order_items, public.order_status_history, public.pending_operations,
  public.audit_logs from anon, authenticated;

grant select on public.profiles, public.stores, public.store_memberships, public.checkout_sessions,
  public.orders, public.order_items, public.order_status_history, public.pending_operations,
  public.audit_logs to authenticated;

-- Users may edit only non-privileged profile columns; role is never client-writable.
grant update (full_name, phone) on public.profiles to authenticated;

-- profiles
drop policy if exists profiles_select on public.profiles;
create policy profiles_select on public.profiles for select to authenticated
  using (id = auth.uid() or public.is_admin());
drop policy if exists profiles_update_own on public.profiles;
create policy profiles_update_own on public.profiles for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());

-- stores
drop policy if exists stores_select on public.stores;
create policy stores_select on public.stores for select to authenticated
  using (is_active or public.is_admin());

-- store_memberships
drop policy if exists memberships_select on public.store_memberships;
create policy memberships_select on public.store_memberships for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

-- checkout_sessions
drop policy if exists checkout_select on public.checkout_sessions;
create policy checkout_select on public.checkout_sessions for select to authenticated
  using (customer_id = auth.uid());

-- orders
drop policy if exists orders_select on public.orders;
create policy orders_select on public.orders for select to authenticated
  using (customer_id = auth.uid() or public.is_store_member(store_id));

-- order_items
drop policy if exists order_items_select on public.order_items;
create policy order_items_select on public.order_items for select to authenticated
  using (exists (
    select 1 from public.orders o where o.id = order_id
      and (o.customer_id = auth.uid() or public.is_store_member(o.store_id))));

-- order_status_history
drop policy if exists order_history_select on public.order_status_history;
create policy order_history_select on public.order_status_history for select to authenticated
  using (exists (
    select 1 from public.orders o where o.id = order_id
      and (o.customer_id = auth.uid() or public.is_store_member(o.store_id))));

-- pending_operations
drop policy if exists pending_ops_select on public.pending_operations;
create policy pending_ops_select on public.pending_operations for select to authenticated
  using (user_id = auth.uid());

-- audit_logs
drop policy if exists audit_select on public.audit_logs;
create policy audit_select on public.audit_logs for select to authenticated
  using (public.is_admin() or (store_id is not null and public.is_store_member(store_id)));

-- Realtime: shopkeepers and customers receive order changes (RLS still applies).
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    begin
      alter publication supabase_realtime add table public.orders;
    exception when duplicate_object then null;
    end;
  end if;
end $$;
