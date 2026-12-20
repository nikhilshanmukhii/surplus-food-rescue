-- =============================================================================
-- SURPLUS FOOD RESCUE — ISOLATED SHARED SCHEMA (sfr_ prefix)
-- Target project: wvcbtaeeplsddnuhtbyb (ise-question-bank)
-- NEVER touches study_notes, study_progress, or any non-sfr_ objects.
-- =============================================================================

create extension if not exists pgcrypto;

-- 1. Drop previous empty draft sfr_* tables/triggers if present (all verified 0 rows)
drop trigger if exists on_auth_user_created_sfr on auth.users;
drop table if exists public.sfr_feedback cascade;
drop table if exists public.sfr_audit_logs cascade;
drop table if exists public.sfr_notifications cascade;
drop table if exists public.sfr_food_reservations cascade;
drop table if exists public.sfr_food_listings cascade;
drop table if exists public.sfr_listings cascade;
drop table if exists public.sfr_profiles cascade;

drop function if exists public.sfr_admin_set_listing_status(uuid, text, text);
drop function if exists public.sfr_admin_set_user_deleted(uuid, boolean);
drop function if exists public.sfr_admin_set_user_suspended(uuid, boolean);
drop function if exists public.sfr_cancel_reservation(uuid);
drop function if exists public.sfr_mark_reservation_collected(uuid);
drop function if exists public.sfr_reserve_food_listing(uuid, int, text);
drop function if exists public.sfr_ensure_profile(text, text);
drop function if exists public.sfr_antispam_listing();
drop function if exists public.sfr_protect_profile_privileges();
drop function if exists public.sfr_handle_new_user();
drop function if exists public.sfr_is_admin();

-- 2. TABLES
create table public.sfr_profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  role text not null check (role in ('donor', 'receiver')),
  full_name text not null,
  phone text,
  org_name text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.sfr_listings (
  id uuid primary key default gen_random_uuid(),
  donor_id uuid not null references public.sfr_profiles(id) on delete cascade,
  title text not null check (char_length(trim(title)) >= 2),
  diet_type text not null check (diet_type in ('veg', 'non_veg', 'vegan')) default 'veg',
  servings int not null check (servings > 0),
  pickup_location text not null check (char_length(trim(pickup_location)) >= 2),
  expires_at timestamptz not null,
  notes text,
  status text not null check (status in ('available', 'claimed', 'picked_up', 'cancelled')) default 'available',
  claimed_by uuid references public.sfr_profiles(id) on delete set null,
  claimed_at timestamptz,
  created_at timestamptz not null default now()
);

create index idx_sfr_listings_donor on public.sfr_listings(donor_id);
create index idx_sfr_listings_claimed_by on public.sfr_listings(claimed_by);
create index idx_sfr_listings_status_exp on public.sfr_listings(status, expires_at);

-- Keep updated_at fresh on sfr_profiles
create or replace function public.sfr_touch_updated_at()
returns trigger language plpgsql security invoker set search_path = public as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

create trigger trg_sfr_profiles_updated_at
  before update on public.sfr_profiles
  for each row execute function public.sfr_touch_updated_at();

-- 3. ATOMIC CLAIM / UNCLAIM RPCs
create or replace function public.sfr_claim_listing(p_listing_id uuid)
returns public.sfr_listings
language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_role text;
  v_listing public.sfr_listings;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  select role into v_role from public.sfr_profiles where id = v_uid;
  if not found then
    raise exception 'Please complete your profile before claiming food.';
  end if;
  if v_role <> 'receiver' then
    raise exception 'Switch your role to Receiver to claim food pickups.';
  end if;

  select * into v_listing
  from public.sfr_listings
  where id = p_listing_id
  for update;

  if not found then
    raise exception 'Food listing not found.';
  end if;
  if v_listing.donor_id = v_uid then
    raise exception 'You cannot claim your own donation.';
  end if;
  if v_listing.status <> 'available' then
    raise exception 'This listing has already been claimed or closed.';
  end if;
  if v_listing.expires_at <= now() then
    raise exception 'This pickup window has expired.';
  end if;

  update public.sfr_listings
  set status = 'claimed',
      claimed_by = v_uid,
      claimed_at = now()
  where id = p_listing_id
  returning * into v_listing;

  return v_listing;
end;
$$;

create or replace function public.sfr_unclaim_listing(p_listing_id uuid)
returns public.sfr_listings
language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_listing public.sfr_listings;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  select * into v_listing
  from public.sfr_listings
  where id = p_listing_id
  for update;

  if not found then
    raise exception 'Food listing not found.';
  end if;
  if v_listing.claimed_by <> v_uid then
    raise exception 'You can only release claims that you made.';
  end if;
  if v_listing.status <> 'claimed' then
    raise exception 'Only claimed listings can be released.';
  end if;

  update public.sfr_listings
  set status = 'available',
      claimed_by = null,
      claimed_at = null
  where id = p_listing_id
  returning * into v_listing;

  return v_listing;
end;
$$;

-- 4. GRANTS (Scoped strictly to sfr_* objects)
revoke all on public.sfr_profiles, public.sfr_listings from anon;
grant select, insert, update on public.sfr_profiles to authenticated;
grant select, insert, update on public.sfr_listings to authenticated;

revoke all on function public.sfr_claim_listing(uuid) from public, anon;
revoke all on function public.sfr_unclaim_listing(uuid) from public, anon;
grant execute on function public.sfr_claim_listing(uuid) to authenticated;
grant execute on function public.sfr_unclaim_listing(uuid) to authenticated;

-- 5. RLS POLICIES
alter table public.sfr_profiles enable row level security;
alter table public.sfr_listings enable row level security;

-- sfr_profiles: own row + matched donor/receiver on claimed/picked_up listings
create policy "sfr_profiles_select_self_or_match" on public.sfr_profiles
  for select to authenticated
  using (
    id = (select auth.uid())
    or exists (
      select 1 from public.sfr_listings l
      where l.status in ('claimed', 'picked_up')
        and (
          (l.donor_id = (select auth.uid()) and l.claimed_by = sfr_profiles.id)
          or (l.claimed_by = (select auth.uid()) and l.donor_id = sfr_profiles.id)
        )
    )
  );

create policy "sfr_profiles_insert_self" on public.sfr_profiles
  for insert to authenticated
  with check (id = (select auth.uid()));

create policy "sfr_profiles_update_self" on public.sfr_profiles
  for update to authenticated
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

-- sfr_listings: authenticated read available (or own/claimed), donor-only insert & update
create policy "sfr_listings_select_visible" on public.sfr_listings
  for select to authenticated
  using (
    status = 'available'
    or donor_id = (select auth.uid())
    or claimed_by = (select auth.uid())
  );

create policy "sfr_listings_insert_donor_only" on public.sfr_listings
  for insert to authenticated
  with check (
    donor_id = (select auth.uid())
    and status = 'available'
    and claimed_by is null
    and exists (
      select 1 from public.sfr_profiles p
      where p.id = (select auth.uid()) and p.role = 'donor'
    )
  );

create policy "sfr_listings_update_donor_only" on public.sfr_listings
  for update to authenticated
  using (donor_id = (select auth.uid()))
  with check (donor_id = (select auth.uid()));

-- 6. REALTIME PUBLICATION
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'sfr_listings'
  ) then
    alter publication supabase_realtime add table public.sfr_listings;
  end if;
end $$;
