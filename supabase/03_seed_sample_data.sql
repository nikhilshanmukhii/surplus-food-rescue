-- =============================================================================
-- SURPLUS FOOD RESCUE — OPTIONAL SAMPLE SEED & ADMIN BOOTSTRAP
-- Run AFTER at least one user signs up via Auth so auth.uid() / profiles exist.
-- Replace '<YOUR_ADMIN_EMAIL>' with your real account email.
-- =============================================================================

-- Promote your account to SYSTEM_OWNER (run manually in SQL Editor):
-- update public.profiles set role = 'SYSTEM_OWNER' where email = '<YOUR_ADMIN_EMAIL>';

-- Sample listings seeded under the first available profile (if none exist yet):
do $$
declare
  v_donor uuid;
begin
  select id into v_donor from public.profiles order by created_at asc limit 1;
  if v_donor is null then
    raise notice 'No profile found yet. Sign in once, then re-run this seed script.';
    return;
  end if;

  if not exists (select 1 from public.food_listings where listing_ref = 'LST-1001') then
    insert into public.food_listings (
      listing_ref, donor_id, title, category, diet_type, listing_type,
      original_price, deal_price, servings_total, servings_left,
      pickup_location, notes, expires_at, status
    ) values
      ('LST-1001', v_donor, 'Veg meals: rice, dal, sabzi', 'Meals', 'VEG', 'FREE_DONATION',
       0, 0, 25, 25, 'Hostel Block A, main gate · 1.2 km', 'Cooked fresh at 7:30 PM. Bring clean containers.', now() + interval '2 hours 30 minutes', 'ACTIVE'),
      ('LST-1002', v_donor, 'Chapati and paneer curry', 'Meals', 'VEG', 'FREE_DONATION',
       0, 0, 12, 12, 'Local restaurant, back door · 2.4 km', 'Packed in foil trays. Cooked at 9:00 PM.', now() + interval '3 hours', 'ACTIVE'),
      ('LST-1003', v_donor, 'Bread and buns', 'Bakery', 'VEG', 'DISCOUNTED_DEAL',
       80, 40, 3, 3, 'City Bakery, Station Rd · 0.8 km', 'Baked fresh today. 50% off surplus loaves.', now() + interval '4 hours', 'ACTIVE'),
      ('LST-1004', v_donor, 'Mixed sweets box', 'Snacks', 'VEG', 'DISCOUNTED_DEAL',
       100, 70, 4, 4, 'Annapurna Sweet Shop · 1.5 km', 'Freshly packed assorted boxes.', now() + interval '4 hours 30 minutes', 'ACTIVE'),
      ('LST-1005', v_donor, 'Dinner combo', 'Meals', 'NON_VEG', 'DISCOUNTED_DEAL',
       150, 90, 6, 6, 'Spice Route Kitchen · 2.4 km', 'Complete meal tray ready for pickup.', now() + interval '3 hours 30 minutes', 'ACTIVE'),
      ('LST-1006', v_donor, 'Fresh fruit & veg crate', 'Groceries', 'VEGAN', 'FREE_DONATION',
       0, 0, 10, 10, 'Campus Organic Mart · 0.6 km', 'Slightly bruised produce, great for cooking.', now() + interval '5 hours', 'PENDING_APPROVAL');
  end if;
end $$;
