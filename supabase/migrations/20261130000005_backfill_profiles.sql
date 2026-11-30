-- Create profiles for any accounts that signed up before the schema existed
-- (the signup trigger only covers users created after migration 01).
-- Role follows the same rule as the trigger: customer or shopkeeper, never admin.
insert into public.profiles (id, full_name, phone, email, role)
select
  u.id,
  left(coalesce(u.raw_user_meta_data ->> 'full_name', ''), 120),
  nullif(u.raw_user_meta_data ->> 'phone', ''),
  u.email,
  case when u.raw_user_meta_data ->> 'role' = 'shopkeeper' then 'shopkeeper' else 'customer' end
from auth.users u
where not exists (select 1 from public.profiles p where p.id = u.id);
