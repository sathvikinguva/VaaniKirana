-- Vaani Kirana — transactional schema (hosted Supabase PostgreSQL)
-- The product catalog is a MOCK held by the backend; there is intentionally no products table.

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------------
-- profiles
-- ---------------------------------------------------------------------------
create table if not exists public.profiles (
  id          uuid primary key references auth.users (id) on delete cascade,
  full_name   text not null default '' check (char_length(full_name) <= 120),
  phone       text check (phone is null or phone ~ '^[0-9+ -]{6,20}$'),
  email       text,
  role        text not null default 'customer' check (role in ('customer', 'shopkeeper', 'admin')),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- stores (preconfigured demo stores)
-- ---------------------------------------------------------------------------
create table if not exists public.stores (
  id           uuid primary key default gen_random_uuid(),
  name         text not null check (char_length(name) between 1 and 120),
  description  text not null default '',
  address      text not null default '',
  city         text not null default '',
  is_active    boolean not null default true,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- store_memberships
-- ---------------------------------------------------------------------------
create table if not exists public.store_memberships (
  id            uuid primary key default gen_random_uuid(),
  store_id      uuid not null references public.stores (id) on delete cascade,
  user_id       uuid not null references public.profiles (id) on delete cascade,
  status        text not null default 'PENDING' check (status in ('PENDING', 'APPROVED', 'REJECTED')),
  requested_at  timestamptz not null default now(),
  approved_at   timestamptz,
  approved_by   uuid references public.profiles (id),
  unique (store_id, user_id),
  check (approved_by is null or approved_by <> user_id)
);
create index if not exists store_memberships_user_idx on public.store_memberships (user_id);
create index if not exists store_memberships_status_idx on public.store_memberships (status);

-- ---------------------------------------------------------------------------
-- checkout_sessions / orders / order_items / order_status_history
-- ---------------------------------------------------------------------------
create table if not exists public.checkout_sessions (
  id               uuid primary key default gen_random_uuid(),
  customer_id      uuid not null references public.profiles (id) on delete restrict,
  status           text not null default 'CONFIRMED' check (status in ('CONFIRMED')),
  total_amount     numeric(12, 2) not null check (total_amount >= 0),
  idempotency_key  text not null check (char_length(idempotency_key) between 8 and 100),
  created_at       timestamptz not null default now(),
  confirmed_at     timestamptz not null default now(),
  unique (customer_id, idempotency_key)
);
create index if not exists checkout_sessions_customer_idx on public.checkout_sessions (customer_id, created_at desc);

create table if not exists public.orders (
  id                   uuid primary key default gen_random_uuid(),
  checkout_session_id  uuid not null references public.checkout_sessions (id) on delete cascade,
  store_id             uuid not null references public.stores (id) on delete restrict,
  customer_id          uuid not null references public.profiles (id) on delete restrict,
  status               text not null default 'PLACED'
                       check (status in ('PLACED', 'ACCEPTED', 'PREPARING', 'READY', 'COMPLETED', 'REJECTED')),
  subtotal             numeric(12, 2) not null check (subtotal >= 0),
  has_uncertain_prices boolean not null default false,
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now(),
  unique (checkout_session_id, store_id)
);
create index if not exists orders_store_idx on public.orders (store_id, created_at desc);
create index if not exists orders_customer_idx on public.orders (customer_id, created_at desc);

create table if not exists public.order_items (
  id                   uuid primary key default gen_random_uuid(),
  order_id             uuid not null references public.orders (id) on delete cascade,
  product_snapshot_id  text not null check (char_length(product_snapshot_id) between 1 and 64),
  product_name         text not null check (char_length(product_name) between 1 and 160),
  quantity             numeric(10, 3) not null check (quantity > 0),
  unit                 text not null check (unit in ('kg', 'g', 'litre', 'ml', 'packet', 'piece', 'dozen')),
  unit_price           numeric(10, 2) check (unit_price is null or unit_price >= 0),
  line_total           numeric(12, 2) check (line_total is null or line_total >= 0),
  price_uncertain      boolean not null default false,
  created_at           timestamptz not null default now(),
  check ((unit_price is null) = (line_total is null))
);
create index if not exists order_items_order_idx on public.order_items (order_id);

create table if not exists public.order_status_history (
  id          uuid primary key default gen_random_uuid(),
  order_id    uuid not null references public.orders (id) on delete cascade,
  old_status  text,
  new_status  text not null,
  changed_by  uuid not null references public.profiles (id),
  created_at  timestamptz not null default now()
);
create index if not exists order_status_history_order_idx on public.order_status_history (order_id, created_at);

-- ---------------------------------------------------------------------------
-- pending AI operations and audit
-- ---------------------------------------------------------------------------
create table if not exists public.pending_operations (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references public.profiles (id) on delete cascade,
  store_id        uuid not null references public.stores (id) on delete cascade,
  operation_type  text not null check (operation_type in
                    ('ADD_PRODUCT', 'SEARCH_PRODUCT', 'UPDATE_PRICE', 'UPDATE_STOCK', 'DEACTIVATE_PRODUCT')),
  payload         jsonb not null,
  status          text not null default 'PENDING'
                  check (status in ('PENDING', 'CONFIRMING', 'EXECUTED', 'REJECTED', 'EXPIRED', 'FAILED')),
  result          jsonb,
  expires_at      timestamptz not null,
  confirmed_at    timestamptz,
  created_at      timestamptz not null default now(),
  check (expires_at > created_at)
);
create index if not exists pending_operations_user_idx on public.pending_operations (user_id, created_at desc);

create table if not exists public.audit_logs (
  id                uuid primary key default gen_random_uuid(),
  user_id           uuid references public.profiles (id) on delete set null,
  store_id          uuid references public.stores (id) on delete set null,
  operation_type    text not null,
  entity_reference  text not null,
  result            text not null check (result in ('SUCCESS', 'FAILURE')),
  details           jsonb not null default '{}'::jsonb,
  created_at        timestamptz not null default now()
);
create index if not exists audit_logs_store_idx on public.audit_logs (store_id, created_at desc);

-- ---------------------------------------------------------------------------
-- updated_at triggers
-- ---------------------------------------------------------------------------
create or replace function public.touch_updated_at() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.updated_at := now();
  return new;
end $$;

drop trigger if exists profiles_touch on public.profiles;
create trigger profiles_touch before update on public.profiles
  for each row execute function public.touch_updated_at();
drop trigger if exists stores_touch on public.stores;
create trigger stores_touch before update on public.stores
  for each row execute function public.touch_updated_at();
drop trigger if exists orders_touch on public.orders;
create trigger orders_touch before update on public.orders
  for each row execute function public.touch_updated_at();

-- ---------------------------------------------------------------------------
-- Profile creation on sign-up. Admin can NEVER be self-assigned here.
-- ---------------------------------------------------------------------------
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  requested text := coalesce(new.raw_user_meta_data ->> 'role', 'customer');
begin
  if requested not in ('customer', 'shopkeeper') then
    requested := 'customer';
  end if;
  insert into public.profiles (id, full_name, phone, email, role)
  values (
    new.id,
    left(coalesce(new.raw_user_meta_data ->> 'full_name', ''), 120),
    nullif(new.raw_user_meta_data ->> 'phone', ''),
    new.email,
    requested
  )
  on conflict (id) do nothing;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();
