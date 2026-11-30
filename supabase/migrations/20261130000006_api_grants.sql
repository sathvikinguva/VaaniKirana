-- Explicit Data API privileges. Newer Supabase projects may not grant API roles
-- access to new tables automatically; without these, PostgREST reports the tables
-- as missing (PGRST205). RLS still restricts what authenticated users can read.
grant usage on schema public to anon, authenticated, service_role;

-- Backend (service_role, bypasses RLS) needs full access for trusted operations.
grant all on all tables in schema public to service_role;
grant all on all sequences in schema public to service_role;

-- Signed-in users: read-only, filtered by RLS policies (writes go through the backend).
grant select on public.profiles, public.stores, public.store_memberships, public.checkout_sessions,
  public.orders, public.order_items, public.order_status_history, public.pending_operations,
  public.audit_logs to authenticated;
grant update (full_name, phone) on public.profiles to authenticated;

-- Trusted RPCs: backend only.
grant execute on function public.create_checkout(uuid, text, jsonb) to service_role;
grant execute on function public.update_order_status(uuid, uuid, text) to service_role;
grant execute on function public.request_store_membership(uuid, uuid) to service_role;
grant execute on function public.review_store_membership(uuid, uuid, boolean) to service_role;
grant execute on function public.is_admin() to authenticated;
grant execute on function public.is_store_member(uuid) to authenticated;

-- Refresh the API schema cache.
notify pgrst, 'reload schema';
