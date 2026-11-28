-- ─────────────────────────────────────────────────────────────────────────────
-- No booking buffer: pre-book any time from now     (from Black Falcon a6ac842)
--
--   • every company's app_settings 'booking'.min_advance_minutes → 0
--   • new companies (seed_company) start at 0 too
-- A company can still set its own buffer later. Past times are still refused.
-- Safe to re-run.
-- ─────────────────────────────────────────────────────────────────────────────

begin;

update public.app_settings
   set value = jsonb_set(coalesce(value, '{}'::jsonb), '{min_advance_minutes}', '0'::jsonb),
       updated_at = now()
 where key = 'booking';

-- Same as db/2026-10-24_platform.sql, with 0 instead of 30.
create or replace function public.seed_company(p_company uuid)
returns void language plpgsql security definer set search_path to 'public' as $$
declare
  c companies%rowtype;
  v_cat uuid;
  r record;
begin
  select * into c from companies where id = p_company;
  if not found then raise exception 'No such company'; end if;
  if exists (select 1 from vehicle_categories where company_id = p_company) then return; end if;

  for r in
    select * from (values
      ('Saloon',    'Comfortable everyday ride, up to 4 passengers'::text, 'car',       4, 2, 2, 2.50, 0, array[10,10,8,6,5,4.5,3.5,3.2,3]::numeric[]),
      ('Estate',    null,                                            'car',       5, 4, 3, 3.50, 1, array[15,14,11,7,7,6,5,3.5,3.2]::numeric[]),
      ('Executive', 'Premium car with professional driver',          'car-front', 4, 3, 3, 5.00, 2, array[15,14,11,7,7,6,5,3.5,3.2]::numeric[]),
      ('MPV',       null,                                            'car-front', 6, 4, 4, 4.00, 3, array[15,14,11,7,7,6,5,3.5,3.2]::numeric[]),
      ('8 Seater',  'Spacious van for groups and luggage, up to 8',  'bus',       8, 6, 6, 4.00, 4, array[18,16,14,12,10,8,7,5,4]::numeric[])
    ) as v(name, description, icon, capacity, suitcases, hand_bags, base_fare, sort_order, rates)
  loop
    insert into vehicle_categories (company_id, name, description, icon, capacity, suitcases, hand_bags, base_fare, sort_order, is_active)
    values (p_company, r.name, r.description, r.icon, r.capacity, r.suitcases, r.hand_bags, r.base_fare, r.sort_order, true)
    returning id into v_cat;

    insert into pricing_bands (company_id, category_id, from_km, to_km, price_per_km, sort_order)
    select p_company, v_cat, b.from_km, b.to_km, r.rates[b.i], b.i - 1
      from (values (1, 0, 2), (2, 2, 3), (3, 3, 4), (4, 4, 5), (5, 5, 10), (6, 10, 25), (7, 25, 40), (8, 40, 50), (9, 50, 1000))
           as b(i, from_km, to_km);
  end loop;

  insert into pricing_rules (company_id, name, charge_type, amount, keyword, start_time, end_time, sort_order, exclude_keywords)
  values
    (p_company, 'Airport surcharge', 'fixed'::charge_type, 10, 'airport', null::time, null::time, 1, null::text),
    (p_company, 'Night rate', 'percentage'::charge_type, 20, null, '23:00'::time, '06:00'::time, 2, 'airport, heathrow, gatwick, stansted');

  insert into app_settings (company_id, key, value) values
    (p_company, 'company', jsonb_build_object('name', c.name, 'currency', 'GBP', 'currency_symbol', '£',
       'timezone', 'Europe/London', 'distance_unit', 'miles', 'support_whatsapp', '')),
    (p_company, 'booking', jsonb_build_object('allow_scheduled', true, 'min_advance_minutes', 0)),
    (p_company, 'child_seat_price', jsonb_build_object('amount', 5)),
    (p_company, 'distance_bands', jsonb_build_object('add_up', true)),
    (p_company, 'fixed_prices', jsonb_build_object('add_extras', false)),
    (p_company, 'notifications', jsonb_build_object('email_from', '', 'sms_sender', '')),
    (p_company, 'dispatch', jsonb_build_object('auto_assign', false, 'sound_alerts', true, 'driver_accept_timeout_seconds', 15)),
    (p_company, 'branding', jsonb_build_object('primary_color', '#1d4ed8', 'dark_color', '#0f172a', 'logo_url', '')),
    (p_company, 'map', jsonb_build_object('default_center_lat', 51.5074, 'default_center_lng', -0.1278, 'default_zoom', 12))
  on conflict do nothing;

  -- Its booking address is /book/<company slug>; another website may already
  -- use that slug, so fall back to a suffixed one.
  insert into websites (company_id, name, slug)
  values (p_company, 'Main website',
          case when exists (select 1 from websites where slug = c.slug)
               then c.slug || '-' || substr(md5(random()::text), 1, 4) else c.slug end);
end $$;
revoke execute on function public.seed_company(uuid) from anon, authenticated, public;
grant execute on function public.seed_company(uuid) to service_role;

commit;

-- Check: every row should say 0.
select value->>'min_advance_minutes' as min_advance_minutes, count(*) from public.app_settings where key = 'booking' group by 1;
