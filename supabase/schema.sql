-- =============================================================================
-- SURPLUS FOOD RESCUE — PRODUCTION SUPABASE SCHEMA (100% RLS, 0 ANON GRANTS)
-- Run in Supabase SQL Editor (idempotent)
-- =============================================================================

create extension if not exists pgcrypto;

-- 1. PROFILES
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null default '',
  email text not null unique,
  phone text,
  org_name text,
  role text not null default 'USER' check (role in ('USER', 'ADMIN', 'SYSTEM_OWNER')),
  is_suspended boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- 2. FOOD LISTINGS (Free Surplus + Discounted Deals)
create table if not exists public.food_listings (
  id uuid primary key default gen_random_uuid(),
  listing_ref text not null unique,
  donor_id uuid not null references public.profiles(id) on delete cascade,
  title text not null check (char_length(title) >= 3),
  category text not null default 'Meals',
  diet_type text not null default 'VEG' check (diet_type in ('VEG', 'NON_VEG', 'VEGAN')),
  listing_type text not null default 'FREE_DONATION' check (listing_type in ('FREE_DONATION', 'DISCOUNTED_DEAL')),
  original_price numeric(10,2) not null default 0,
  deal_price numeric(10,2) not null default 0,
  servings_total int not null check (servings_total > 0),
  servings_left int not null check (servings_left >= 0),
  pickup_location text not null,
  notes text,
  photo_path text,
  expires_at timestamptz not null,
  status text not null default 'PENDING_APPROVAL'
    check (status in ('PENDING_APPROVAL', 'ACTIVE', 'CLAIMED_OUT', 'EXPIRED', 'REJECTED', 'DELETED')),
  deleted_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- 3. FOOD RESERVATIONS (Atomic Pickup Codes)
create table if not exists public.food_reservations (
  id uuid primary key default gen_random_uuid(),
  pickup_code text not null unique,
  listing_id uuid not null references public.food_listings(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  servings_reserved int not null default 1 check (servings_reserved > 0),
  status text not null default 'RESERVED' check (status in ('RESERVED', 'PICKED_UP', 'CANCELLED')),
  picked_up_at timestamptz,
  created_at timestamptz not null default now()
);

-- 4. NOTIFICATIONS
create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  title text not null,
  body text not null,
  is_read boolean not null default false,
  created_at timestamptz not null default now()
);

-- 5. AUDIT LOGS (Append-Only)
create table if not exists public.audit_logs (
  id uuid primary key default gen_random_uuid(),
  actor_id uuid references public.profiles(id) on delete set null,
  action text not null,
  target_ref text,
  details text,
  created_at timestamptz not null default now()
);

-- Helper: Is Admin or System Owner
create or replace function public.is_food_admin()
returns boolean language sql stable security definer as $$
  select exists (
    select 1 from public.profiles
    where id = auth.uid() and role in ('ADMIN', 'SYSTEM_OWNER') and not is_suspended
  );
$$;

-- Auto-create profile on signup
create or replace function public.handle_new_food_user()
returns trigger language plpgsql security definer as $$
begin
  insert into public.profiles (id, email, full_name)
  values (
    new.id,
    coalesce(new.email, ''),
    coalesce(new.raw_user_meta_data->>'full_name', split_part(coalesce(new.email, 'User'), '@', 1))
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_food on auth.users;
create trigger on_auth_user_created_food
  after insert on auth.users
  for each row execute function public.handle_new_food_user();

-- Anti-Spam Trigger: Max 10 active listings/day per donor
create or replace function public.trg_food_antispam_listing()
returns trigger language plpgsql as $$
declare cnt int;
begin
  select count(*) into cnt from public.food_listings
  where donor_id = new.donor_id and created_at > now() - interval '24 hours' and status <> 'DELETED';
  if cnt >= 10 then
    raise exception 'Daily listing limit reached (max 10 surplus posts per 24 hours).';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_zz_food_antispam_listing on public.food_listings;
create trigger trg_zz_food_antispam_listing
  before insert on public.food_listings
  for each row execute function public.trg_food_antispam_listing();

-- Atomic Reservation RPC (prevents double-claiming last plate)
create or replace function public.reserve_food_listing(p_listing_id uuid, p_servings int default 1)
returns public.food_reservations
language plpgsql security definer as $$
declare
  v_listing public.food_listings;
  v_active_res int;
  v_code text;
  v_res public.food_reservations;
begin
  if auth.uid() is null then raise exception 'Authentication required.'; end if;
  if p_servings < 1 or p_servings > 5 then raise exception 'Reserve between 1 and 5 servings.'; end if;

  select count(*) into v_active_res from public.food_reservations
  where user_id = auth.uid() and status = 'RESERVED';
  if v_active_res >= 5 then raise exception 'Maximum 5 active pickups allowed at once.'; end if;

  select * into v_listing from public.food_listings where id = p_listing_id for update;
  if not found then raise exception 'Food listing not found.'; end if;
  if v_listing.status <> 'ACTIVE' or v_listing.expires_at <= now() then
    raise exception 'This food listing is no longer available.';
  end if;
  if v_listing.servings_left < p_servings then
    raise exception 'Not enough servings left.';
  end if;

  update public.food_listings
  set servings_left = servings_left - p_servings,
      status = case when servings_left - p_servings = 0 then 'CLAIMED_OUT' else 'ACTIVE' end,
      updated_at = now()
  where id = p_listing_id;

  v_code := 'FD-' || to_char(now(), 'YYYY') || '-' || upper(substr(encode(gen_random_bytes(3), 'hex'), 1, 5));

  insert into public.food_reservations (pickup_code, listing_id, user_id, servings_reserved)
  values (v_code, p_listing_id, auth.uid(), p_servings)
  returning * into v_res;

  return v_res;
end;
$$;

-- Enable RLS on all tables & revoke anon access
alter table public.profiles enable row level security;
alter table public.food_listings enable row level security;
alter table public.food_reservations enable row level security;
alter table public.notifications enable row level security;
alter table public.audit_logs enable row level security;

revoke all on all tables in schema public from anon;

-- Policies: Profiles
drop policy if exists "profiles_select_self_or_admin" on public.profiles;
create policy "profiles_select_self_or_admin" on public.profiles
  for select to authenticated using (id = auth.uid() or public.is_food_admin());

drop policy if exists "profiles_update_self" on public.profiles;
create policy "profiles_update_self" on public.profiles
  for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

-- Policies: Food Listings
drop policy if exists "listings_select_active_or_owner_or_admin" on public.food_listings;
create policy "listings_select_active_or_owner_or_admin" on public.food_listings
  for select to authenticated using (
    status in ('ACTIVE', 'CLAIMED_OUT') or donor_id = auth.uid() or public.is_food_admin()
  );

drop policy if exists "listings_insert_authenticated" on public.food_listings;
create policy "listings_insert_authenticated" on public.food_listings
  for insert to authenticated with check (donor_id = auth.uid());

drop policy if exists "listings_update_donor_or_admin" on public.food_listings;
create policy "listings_update_donor_or_admin" on public.food_listings
  for update to authenticated using (donor_id = auth.uid() or public.is_food_admin());

-- Policies: Reservations
drop policy if exists "res_select_self_or_donor_or_admin" on public.food_reservations;
create policy "res_select_self_or_donor_or_admin" on public.food_reservations
  for select to authenticated using (
    user_id = auth.uid() or public.is_food_admin() or
    exists (select 1 from public.food_listings l where l.id = listing_id and l.donor_id = auth.uid())
  );

-- Policies: Notifications
drop policy if exists "notif_self" on public.notifications;
create policy "notif_self" on public.notifications
  for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

-- Policies: Audit Logs
drop policy if exists "audit_admin_read" on public.audit_logs;
create policy "audit_admin_read" on public.audit_logs
  for select to authenticated using (public.is_food_admin());
