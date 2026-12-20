-- =============================================================================
-- SAVE MEAL v2 — 2-INTERFACE SCHEMA, AUDIT LOG, ANTI-SPAM & SOFT-DELETE
-- Target project: wvcbtaeeplsddnuhtbyb (ise-question-bank)
-- Scoped strictly to sfr_* objects (study_notes & study_progress untouched).
-- Idempotent & recursion-free.
-- =============================================================================

create extension if not exists pgcrypto;

-- 1. Columns on public.sfr_listings
create or replace function public.sfr_gen_ref_code()
returns text
language sql
volatile
security invoker
set search_path = public, extensions
as $$
  select 'SM-' || upper(substr(encode(extensions.gen_random_bytes(3), 'hex'), 1, 6));
$$;

alter table public.sfr_listings
  add column if not exists ref_code text,
  add column if not exists category text not null default 'Meals',
  add column if not exists drop_off_note text,
  add column if not exists deleted_at timestamptz,
  add column if not exists deleted_by uuid references auth.users(id) on delete set null,
  add column if not exists picked_up_at timestamptz;

update public.sfr_listings
set ref_code = public.sfr_gen_ref_code()
where ref_code is null;

alter table public.sfr_listings
  alter column ref_code set default public.sfr_gen_ref_code(),
  alter column ref_code set not null;

do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'sfr_listings_ref_code_key'
  ) then
    alter table public.sfr_listings add constraint sfr_listings_ref_code_key unique (ref_code);
  end if;
end $$;

create index if not exists idx_sfr_listings_deleted_at on public.sfr_listings(deleted_at);
create index if not exists idx_sfr_listings_ref_code on public.sfr_listings(ref_code);

-- 2. Activity Log table
create table if not exists public.sfr_activity_log (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid references public.sfr_listings(id) on delete set null,
  ref_code text,
  actor_id uuid,
  actor_name text,
  actor_role text,
  action text not null check (action in (
    'posted', 'claimed', 'unclaimed', 'handover_confirmed',
    'picked_up', 'cancelled', 'soft_deleted', 'restored', 'permanently_deleted'
  )),
  details text,
  created_at timestamptz not null default now()
);

create index if not exists idx_sfr_activity_created on public.sfr_activity_log(created_at desc);
create index if not exists idx_sfr_activity_listing on public.sfr_activity_log(listing_id);

alter table public.sfr_activity_log enable row level security;
revoke all on public.sfr_activity_log from anon;
revoke insert, update, delete, truncate on public.sfr_activity_log from authenticated;
grant select on public.sfr_activity_log to authenticated;

-- Helper: check if caller is donor or receiver on a listing (breaks RLS recursion)
create or replace function public.sfr_is_involved_in_listing(p_listing_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.sfr_listings l
    where l.id = p_listing_id
      and (l.donor_id = (select auth.uid()) or l.claimed_by = (select auth.uid()))
  );
$$;

revoke all on function public.sfr_is_involved_in_listing(uuid) from public, anon;
grant execute on function public.sfr_is_involved_in_listing(uuid) to authenticated;

drop policy if exists "sfr_activity_select_allowed" on public.sfr_activity_log;
create policy "sfr_activity_select_allowed"
  on public.sfr_activity_log
  for select
  to authenticated
  using (
    public.is_sfr_admin()
    or actor_id = (select auth.uid())
    or (listing_id is not null and public.sfr_is_involved_in_listing(listing_id))
  );

-- Internal activity logger (never directly callable by clients)
create or replace function public.sfr_write_activity(
  p_listing_id uuid,
  p_ref_code text,
  p_action text,
  p_details text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_name text := 'System';
  v_role text := 'system';
  v_email text := coalesce((select auth.jwt()) ->> 'email', '');
begin
  if v_uid is not null then
    if public.is_sfr_admin() then
      v_role := 'admin';
    end if;
    select full_name, case when v_role = 'admin' then 'admin' else role end
      into v_name, v_role
      from public.sfr_profiles
      where id = v_uid;
    v_name := coalesce(nullif(v_name, ''), nullif(split_part(v_email, '@', 1), ''), 'User');
    v_role := coalesce(v_role, 'user');
  end if;

  insert into public.sfr_activity_log (listing_id, ref_code, actor_id, actor_name, actor_role, action, details)
  values (p_listing_id, p_ref_code, v_uid, v_name, v_role, p_action, p_details);
end;
$$;

revoke all on function public.sfr_write_activity(uuid, text, text, text) from public, anon, authenticated;

-- 3. Before-Insert Anti-Spam & Ref-Code Guard (max 3/hr, max 5 open per non-admin donor)
create or replace function public.sfr_before_insert_listing()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_recent_hr int;
  v_open_cnt int;
begin
  if new.ref_code is null or trim(new.ref_code) = '' then
    new.ref_code := public.sfr_gen_ref_code();
  end if;
  if new.category is null or trim(new.category) = '' then
    new.category := 'Meals';
  end if;

  if not public.is_sfr_admin() then
    select count(*) into v_recent_hr
    from public.sfr_listings
    where donor_id = new.donor_id
      and created_at > now() - interval '1 hour'
      and deleted_at is null;
    if v_recent_hr >= 3 then
      raise exception 'Rate limit reached: maximum 3 new listings per hour.';
    end if;

    select count(*) into v_open_cnt
    from public.sfr_listings
    where donor_id = new.donor_id
      and status in ('available', 'claimed')
      and deleted_at is null
      and expires_at > now();
    if v_open_cnt >= 5 then
      raise exception 'Open listing limit reached: maximum 5 active listings at a time.';
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists trg_sfr_before_insert_listing on public.sfr_listings;
create trigger trg_sfr_before_insert_listing
  before insert on public.sfr_listings
  for each row execute function public.sfr_before_insert_listing();

-- 4. Before-Update picked_up_at timestamp helper
create or replace function public.sfr_before_update_listing()
returns trigger
language plpgsql
security invoker
set search_path = public
as $$
begin
  if new.status = 'picked_up' and old.status is distinct from 'picked_up' and new.picked_up_at is null then
    new.picked_up_at := now();
  end if;
  return new;
end;
$$;

drop trigger if exists trg_sfr_before_update_listing on public.sfr_listings;
create trigger trg_sfr_before_update_listing
  before update on public.sfr_listings
  for each row execute function public.sfr_before_update_listing();

-- 5. After Insert/Update/Delete Auto Activity Logger
create or replace function public.sfr_after_listing_audit()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    perform public.sfr_write_activity(new.id, new.ref_code, 'posted', new.title || ' (' || new.servings || ' servings · ' || new.category || ')');
    return new;
  elsif tg_op = 'UPDATE' then
    if old.deleted_at is null and new.deleted_at is not null then
      perform public.sfr_write_activity(new.id, new.ref_code, 'soft_deleted', new.title || ' moved to Trash');
    elsif old.deleted_at is not null and new.deleted_at is null then
      perform public.sfr_write_activity(new.id, new.ref_code, 'restored', new.title || ' restored from Trash');
    elsif old.status = 'available' and new.status = 'claimed' then
      perform public.sfr_write_activity(new.id, new.ref_code, 'claimed', new.title || ' claimed for pickup');
    elsif old.status = 'claimed' and new.status = 'available' then
      perform public.sfr_write_activity(new.id, new.ref_code, 'unclaimed', new.title || ' claim released back to feed');
    elsif old.status is distinct from 'picked_up' and new.status = 'picked_up' then
      perform public.sfr_write_activity(new.id, new.ref_code, 'picked_up', new.title || ' handover confirmed');
    elsif old.status is distinct from 'cancelled' and new.status = 'cancelled' then
      perform public.sfr_write_activity(new.id, new.ref_code, 'cancelled', new.title || ' cancelled');
    end if;
    return new;
  elsif tg_op = 'DELETE' then
    -- listing_id set to null because row is being deleted
    perform public.sfr_write_activity(null, old.ref_code, 'permanently_deleted', old.title || ' permanently deleted');
    return old;
  end if;
  return null;
end;
$$;

drop trigger if exists trg_sfr_after_listing_audit on public.sfr_listings;
create trigger trg_sfr_after_listing_audit
  after insert or update or delete on public.sfr_listings
  for each row execute function public.sfr_after_listing_audit();

-- 6. Harden claim/unclaim RPCs to ignore soft-deleted items & add Soft-Delete / Restore / Admin Release RPCs
create or replace function public.sfr_claim_listing(p_listing_id uuid)
returns public.sfr_listings
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_role text;
  v_listing public.sfr_listings;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;
  select role into v_role from public.sfr_profiles where id = v_uid;
  if not found then raise exception 'Please complete your profile before claiming food.'; end if;
  if v_role <> 'receiver' then raise exception 'Switch your role to Receiver to claim food pickups.'; end if;

  select * into v_listing from public.sfr_listings where id = p_listing_id for update;
  if not found or v_listing.deleted_at is not null then raise exception 'Food listing not found.'; end if;
  if v_listing.donor_id = v_uid then raise exception 'You cannot claim your own donation.'; end if;
  if v_listing.status <> 'available' then raise exception 'This listing has already been claimed or closed.'; end if;
  if v_listing.expires_at <= now() then raise exception 'This pickup window has expired.'; end if;

  update public.sfr_listings
  set status = 'claimed', claimed_by = v_uid, claimed_at = now()
  where id = p_listing_id
  returning * into v_listing;
  return v_listing;
end;
$$;

create or replace function public.sfr_unclaim_listing(p_listing_id uuid)
returns public.sfr_listings
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_listing public.sfr_listings;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;
  select * into v_listing from public.sfr_listings where id = p_listing_id for update;
  if not found or v_listing.deleted_at is not null then raise exception 'Food listing not found.'; end if;
  if v_listing.claimed_by <> v_uid and not public.is_sfr_admin() then
    raise exception 'You can only release claims that you made.';
  end if;
  if v_listing.status <> 'claimed' then raise exception 'Only claimed listings can be released.'; end if;

  update public.sfr_listings
  set status = 'available', claimed_by = null, claimed_at = null
  where id = p_listing_id
  returning * into v_listing;
  return v_listing;
end;
$$;

create or replace function public.sfr_soft_delete_listing(p_listing_id uuid)
returns public.sfr_listings
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_listing public.sfr_listings;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;
  select * into v_listing from public.sfr_listings where id = p_listing_id for update;
  if not found then raise exception 'Listing not found.'; end if;
  if v_listing.donor_id <> v_uid and not public.is_sfr_admin() then
    raise exception 'Not authorized to remove this listing.';
  end if;
  if v_listing.deleted_at is not null then return v_listing; end if;

  update public.sfr_listings
  set deleted_at = now(), deleted_by = v_uid
  where id = p_listing_id
  returning * into v_listing;
  return v_listing;
end;
$$;

create or replace function public.sfr_restore_listing(p_listing_id uuid)
returns public.sfr_listings
language plpgsql
security definer
set search_path = public
as $$
declare
  v_listing public.sfr_listings;
begin
  if not public.is_sfr_admin() then
    raise exception 'Only admins can restore deleted listings.';
  end if;
  select * into v_listing from public.sfr_listings where id = p_listing_id for update;
  if not found then raise exception 'Listing not found.'; end if;

  update public.sfr_listings
  set deleted_at = null, deleted_by = null
  where id = p_listing_id
  returning * into v_listing;
  return v_listing;
end;
$$;

revoke all on function public.sfr_soft_delete_listing(uuid) from public, anon;
revoke all on function public.sfr_restore_listing(uuid) from public, anon;
revoke all on function public.sfr_claim_listing(uuid) from public, anon;
revoke all on function public.sfr_unclaim_listing(uuid) from public, anon;

grant execute on function public.sfr_soft_delete_listing(uuid) to authenticated;
grant execute on function public.sfr_restore_listing(uuid) to authenticated;
grant execute on function public.sfr_claim_listing(uuid) to authenticated;
grant execute on function public.sfr_unclaim_listing(uuid) to authenticated;

-- 7. Ensure soft-deleted items are hidden from non-admin SELECT on sfr_listings
drop policy if exists "sfr_listings_select_visible" on public.sfr_listings;
create policy "sfr_listings_select_visible" on public.sfr_listings
  for select to authenticated
  using (
    deleted_at is null
    and (
      status = 'available'
      or donor_id = (select auth.uid())
      or claimed_by = (select auth.uid())
    )
  );

-- 8. Realtime publication
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'sfr_listings'
  ) then
    alter publication supabase_realtime add table public.sfr_listings;
  end if;
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'sfr_activity_log'
  ) then
    alter publication supabase_realtime add table public.sfr_activity_log;
  end if;
end $$;
