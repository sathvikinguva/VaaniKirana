-- Preconfigured demo stores. IDs match backend/app/data/catalog_seed.json.
insert into public.stores (id, name, description, address, city) values
  ('11111111-1111-4111-8111-111111111111', 'Sri Lakshmi Kirana', 'Grains, pulses and daily essentials', 'Plot 12, Main Road, Ameerpet', 'Hyderabad'),
  ('22222222-2222-4222-8222-222222222222', 'Sai General Store', 'Dairy, bakery and fresh produce', '4-1-22, Market Street, Kukatpally', 'Hyderabad'),
  ('33333333-3333-4333-8333-333333333333', 'Venkateswara Provisions', 'Oils, flour and household needs', '7-3, Temple Road, Dilsukhnagar', 'Hyderabad')
on conflict (id) do nothing;
