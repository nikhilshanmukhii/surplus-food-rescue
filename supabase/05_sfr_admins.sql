-- =============================================================================
-- SURPLUS FOOD RESCUE — ADMIN ALLOWLIST & MODERATION POLICIES (sfr_ prefix)
-- Target project: wvcbtaeeplsddnuhtbyb (ise-question-bank)
-- Add more admins anytime with:
--   insert into public.sfr_admins (email) values ('friend@gmail.com') on conflict do nothing;
-- =============================================================================

-- 1. Admin allowlist table (supports 2+ admins cleanly)
create table if not exists public.sfr_admins (
  email text primary key,
  added_at timestamptz not null default now()
);

alter table public.sfr_admins enable row level security;

revoke all on public.sfr_admins from anon;
revoke insert, update, delete, truncate on public.sfr_admins from authenticated;
grant select on public.sfr_admins to authenticated;

-- Seed primary admin (add second admin email once provided)
insert into public.sfr_admins (email)
values
  ('nikhil.shanmukhii@gmail.com')
on conflict (email) do nothing;

-- 2. Reusable server-side admin check (case-insensitive)
create or replace function public.is_sfr_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.sfr_admins
    where lower(email) = lower(coalesce((select auth.jwt()) ->> 'email', ''))
  );
$$;

revoke all on function public.is_sfr_admin() from public, anon;
grant execute on function public.is_sfr_admin() to authenticated;

-- Only signed-in users can check if their own email is in sfr_admins
drop policy if exists "sfr_admins_self_read" on public.sfr_admins;
create policy "sfr_admins_self_read"
  on public.sfr_admins
  for select
  to authenticated
  using (lower(email) = lower(coalesce((select auth.jwt()) ->> 'email', '')));

-- 3. Grant admins full moderation access on sfr_listings & sfr_profiles
grant delete on public.sfr_listings to authenticated;

drop policy if exists "sfr_listings_admin_all" on public.sfr_listings;
create policy "sfr_listings_admin_all"
  on public.sfr_listings
  for all
  to authenticated
  using (public.is_sfr_admin())
  with check (public.is_sfr_admin());

drop policy if exists "sfr_profiles_admin_read" on public.sfr_profiles;
create policy "sfr_profiles_admin_read"
  on public.sfr_profiles
  for select
  to authenticated
  using (public.is_sfr_admin());
