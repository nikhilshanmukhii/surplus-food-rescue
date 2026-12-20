-- =============================================================================
-- SURPLUS FOOD RESCUE — FIX RLS INFINITE RECURSION (42P17)
-- Caught by live E2E test: sfr_listings INSERT checked sfr_profiles SELECT,
-- which queried sfr_listings SELECT. Break the cycle with two narrow
-- SECURITY DEFINER helpers (revoked from public & anon).
-- =============================================================================

create or replace function public.sfr_is_donor()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.sfr_profiles
    where id = (select auth.uid()) and role = 'donor'
  );
$$;

create or replace function public.sfr_is_matched_profile(p_profile_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.sfr_listings l
    where l.status in ('claimed', 'picked_up')
      and (
        (l.donor_id = (select auth.uid()) and l.claimed_by = p_profile_id)
        or (l.claimed_by = (select auth.uid()) and l.donor_id = p_profile_id)
      )
  );
$$;

revoke all on function public.sfr_is_donor() from public, anon;
revoke all on function public.sfr_is_matched_profile(uuid) from public, anon;
grant execute on function public.sfr_is_donor() to authenticated;
grant execute on function public.sfr_is_matched_profile(uuid) to authenticated;

drop policy if exists "sfr_profiles_select_self_or_match" on public.sfr_profiles;
create policy "sfr_profiles_select_self_or_match" on public.sfr_profiles
  for select to authenticated
  using (id = (select auth.uid()) or public.sfr_is_matched_profile(id));

drop policy if exists "sfr_listings_insert_donor_only" on public.sfr_listings;
create policy "sfr_listings_insert_donor_only" on public.sfr_listings
  for insert to authenticated
  with check (
    donor_id = (select auth.uid())
    and status = 'available'
    and claimed_by is null
    and public.sfr_is_donor()
  );
