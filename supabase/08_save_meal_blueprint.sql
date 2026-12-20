-- =============================================================================
-- SAVE MEAL v3 — COMPLETE BLUEPRINT MIGRATION
-- Target project: wvcbtaeeplsddnuhtbyb (ise-question-bank)
-- Isolated sfr_* objects & sfr-photos bucket ONLY.
-- Zero overlap with study_notes, study_progress, study-images, or study-pdfs.
-- =============================================================================

-- 1. Additional operational columns on public.sfr_listings
alter table public.sfr_listings
  add column if not exists photo_url text,
  add column if not exists drop_off_confirmed boolean not null default false,
  add column if not exists claim_approved boolean not null default false;

-- 2. In-app notifications table (public.sfr_notifications)
create table if not exists public.sfr_notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  listing_id uuid references public.sfr_listings(id) on delete set null,
  title text not null,
  body text not null,
  read_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists idx_sfr_notifs_user_created on public.sfr_notifications(user_id, created_at desc);

alter table public.sfr_notifications enable row level security;
revoke all on public.sfr_notifications from anon;
revoke insert, truncate on public.sfr_notifications from authenticated;
grant select, update, delete on public.sfr_notifications to authenticated;

drop policy if exists "sfr_notifs_self_select" on public.sfr_notifications;
create policy "sfr_notifs_self_select" on public.sfr_notifications
  for select to authenticated using (user_id = (select auth.uid()) or public.is_sfr_admin());

drop policy if exists "sfr_notifs_self_update" on public.sfr_notifications;
create policy "sfr_notifs_self_update" on public.sfr_notifications
  for update to authenticated using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

drop policy if exists "sfr_notifs_self_delete" on public.sfr_notifications;
create policy "sfr_notifs_self_delete" on public.sfr_notifications
  for delete to authenticated using (user_id = (select auth.uid()));

-- 3. Feedback table (public.sfr_feedback)
create table if not exists public.sfr_feedback (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references auth.users(id) on delete set null,
  user_name text,
  user_email text,
  message text not null check (char_length(trim(message)) >= 3),
  status text not null default 'open' check (status in ('open', 'resolved')),
  created_at timestamptz not null default now()
);

alter table public.sfr_feedback enable row level security;
revoke all on public.sfr_feedback from anon;
grant select, insert, update, delete on public.sfr_feedback to authenticated;

drop policy if exists "sfr_feedback_insert_auth" on public.sfr_feedback;
create policy "sfr_feedback_insert_auth" on public.sfr_feedback
  for insert to authenticated with check (user_id = (select auth.uid()));

drop policy if exists "sfr_feedback_select_own_or_admin" on public.sfr_feedback;
create policy "sfr_feedback_select_own_or_admin" on public.sfr_feedback
  for select to authenticated using (user_id = (select auth.uid()) or public.is_sfr_admin());

drop policy if exists "sfr_feedback_admin_update" on public.sfr_feedback;
create policy "sfr_feedback_admin_update" on public.sfr_feedback
  for update to authenticated using (public.is_sfr_admin()) with check (public.is_sfr_admin());

drop policy if exists "sfr_feedback_admin_delete" on public.sfr_feedback;
create policy "sfr_feedback_admin_delete" on public.sfr_feedback
  for delete to authenticated using (public.is_sfr_admin());

-- 4. Single-row config table (public.sfr_settings)
create table if not exists public.sfr_settings (
  id int primary key default 1 check (id = 1),
  notify_new_meal boolean not null default true,
  notify_claim boolean not null default true,
  notify_expiring_soon boolean not null default true,
  notify_handover boolean not null default true,
  expiring_soon_hours int not null default 2 check (expiring_soon_hours between 1 and 24),
  max_posts_per_hour int not null default 3 check (max_posts_per_hour between 1 and 50),
  max_open_listings int not null default 5 check (max_open_listings between 1 and 50),
  user_capacity int not null default 5000 check (user_capacity >= 100),
  updated_at timestamptz not null default now()
);

insert into public.sfr_settings (id) values (1) on conflict (id) do nothing;

alter table public.sfr_settings enable row level security;
revoke all on public.sfr_settings from anon;
revoke insert, delete, truncate on public.sfr_settings from authenticated;
grant select, update on public.sfr_settings to authenticated;

drop policy if exists "sfr_settings_read_auth" on public.sfr_settings;
create policy "sfr_settings_read_auth" on public.sfr_settings
  for select to authenticated using (true);

drop policy if exists "sfr_settings_admin_update" on public.sfr_settings;
create policy "sfr_settings_admin_update" on public.sfr_settings
  for update to authenticated using (public.is_sfr_admin()) with check (public.is_sfr_admin());

-- 5. Admin Oversight RPCs (protects primary owner nikhil.shanmukhii@gmail.com)
create or replace function public.sfr_add_admin(p_email text)
returns public.sfr_admins
language plpgsql security definer set search_path = public as $$
declare
  v_email text := lower(trim(coalesce(p_email, '')));
  v_row public.sfr_admins;
begin
  if not public.is_sfr_admin() then raise exception 'Admin access required.'; end if;
  if v_email = '' or position('@' in v_email) = 0 then raise exception 'Enter a valid email address.'; end if;
  insert into public.sfr_admins (email) values (v_email)
  on conflict (email) do update set email = excluded.email
  returning * into v_row;
  return v_row;
end;
$$;

create or replace function public.sfr_remove_admin(p_email text)
returns boolean
language plpgsql security definer set search_path = public as $$
declare
  v_email text := lower(trim(coalesce(p_email, '')));
begin
  if not public.is_sfr_admin() then raise exception 'Admin access required.'; end if;
  if v_email = 'nikhil.shanmukhii@gmail.com' then
    raise exception 'Primary System Owner (nikhil.shanmukhii@gmail.com) cannot be removed.';
  end if;
  delete from public.sfr_admins where lower(email) = v_email;
  return found;
end;
$$;

revoke all on function public.sfr_add_admin(text) from public, anon;
revoke all on function public.sfr_remove_admin(text) from public, anon;
grant execute on function public.sfr_add_admin(text) to authenticated;
grant execute on function public.sfr_remove_admin(text) to authenticated;

-- 6. Admin read all sfr_admins (needed for Admin Oversight view)
drop policy if exists "sfr_admins_self_read" on public.sfr_admins;
create policy "sfr_admins_self_or_admin_read" on public.sfr_admins
  for select to authenticated
  using (
    lower(email) = lower(coalesce((select auth.jwt()) ->> 'email', ''))
    or public.is_sfr_admin()
  );

-- 7. Dynamic Anti-Spam Trigger reading sfr_settings caps (admins bypass)
create or replace function public.sfr_before_insert_listing()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_recent_hr int;
  v_open_cnt int;
  v_max_hr int := 3;
  v_max_open int := 5;
begin
  if new.ref_code is null or trim(new.ref_code) = '' then
    new.ref_code := public.sfr_gen_ref_code();
  end if;
  if new.category is null or trim(new.category) = '' then
    new.category := 'Meals';
  end if;

  if not public.is_sfr_admin() then
    select coalesce(max_posts_per_hour, 3), coalesce(max_open_listings, 5)
      into v_max_hr, v_max_open from public.sfr_settings where id = 1;

    select count(*) into v_recent_hr from public.sfr_listings
    where donor_id = new.donor_id and created_at > now() - interval '1 hour' and deleted_at is null;
    if v_recent_hr >= v_max_hr then
      raise exception 'Rate limit reached: maximum % new listings per hour.', v_max_hr;
    end if;

    select count(*) into v_open_cnt from public.sfr_listings
    where donor_id = new.donor_id and status in ('available', 'claimed') and deleted_at is null and expires_at > now();
    if v_open_cnt >= v_max_open then
      raise exception 'Open listing limit reached: maximum % active listings at a time.', v_max_open;
    end if;
  end if;
  return new;
end;
$$;

-- 8. Enhanced Activity + Notification Trigger on sfr_listings
create or replace function public.sfr_after_listing_audit()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_notify_claim boolean := true;
  v_notify_handover boolean := true;
begin
  select coalesce(notify_claim, true), coalesce(notify_handover, true)
    into v_notify_claim, v_notify_handover from public.sfr_settings where id = 1;

  if tg_op = 'INSERT' then
    perform public.sfr_write_activity(new.id, new.ref_code, 'posted', new.title || ' (' || new.servings || ' servings · ' || new.category || ')');
    return new;
  elsif tg_op = 'UPDATE' then
    if old.deleted_at is null and new.deleted_at is not null then
      perform public.sfr_write_activity(new.id, new.ref_code, 'soft_deleted', new.title || ' moved to Trash');
    elsif old.deleted_at is not null and new.deleted_at is null then
      perform public.sfr_write_activity(new.id, new.ref_code, 'restored', new.title || ' restored from Trash');
    elsif not old.drop_off_confirmed and new.drop_off_confirmed then
      perform public.sfr_write_activity(new.id, new.ref_code, 'handover_confirmed', new.title || ' drop-off confirmed at desk');
      insert into public.sfr_notifications (user_id, listing_id, title, body)
      values (new.donor_id, new.id, 'Drop-off confirmed (' || new.ref_code || ')', new.title || ' is confirmed at the pickup desk.');
    elsif not old.claim_approved and new.claim_approved and new.claimed_by is not null then
      perform public.sfr_write_activity(new.id, new.ref_code, 'handover_confirmed', new.title || ' claim approved for handover');
      if v_notify_claim then
        insert into public.sfr_notifications (user_id, listing_id, title, body)
        values (new.claimed_by, new.id, 'Claim approved (' || new.ref_code || ')', new.title || ' is ready for pickup.');
      end if;
    elsif old.status = 'available' and new.status = 'claimed' then
      perform public.sfr_write_activity(new.id, new.ref_code, 'claimed', new.title || ' claimed for pickup');
      if v_notify_claim then
        insert into public.sfr_notifications (user_id, listing_id, title, body)
        values (new.donor_id, new.id, 'Meal claimed (' || new.ref_code || ')', 'A receiver claimed ' || new.title || '.');
      end if;
    elsif old.status = 'claimed' and new.status = 'available' then
      perform public.sfr_write_activity(new.id, new.ref_code, 'unclaimed', new.title || ' claim released back to feed');
      if v_notify_claim then
        insert into public.sfr_notifications (user_id, listing_id, title, body)
        values (new.donor_id, new.id, 'Claim released (' || new.ref_code || ')', new.title || ' is back on the live feed.');
      end if;
    elsif old.status is distinct from 'picked_up' and new.status = 'picked_up' then
      perform public.sfr_write_activity(new.id, new.ref_code, 'picked_up', new.title || ' handover completed');
      if v_notify_handover then
        insert into public.sfr_notifications (user_id, listing_id, title, body)
        values (new.donor_id, new.id, 'Handover complete (' || new.ref_code || ')', new.title || ' marked Picked Up.');
        if new.claimed_by is not null then
          insert into public.sfr_notifications (user_id, listing_id, title, body)
          values (new.claimed_by, new.id, 'Pickup complete (' || new.ref_code || ')', 'Thank you for rescuing ' || new.title || '.');
        end if;
      end if;
    elsif old.status is distinct from 'cancelled' and new.status = 'cancelled' then
      perform public.sfr_write_activity(new.id, new.ref_code, 'cancelled', new.title || ' cancelled');
    end if;
    return new;
  elsif tg_op = 'DELETE' then
    perform public.sfr_write_activity(null, old.ref_code, 'permanently_deleted', old.title || ' permanently deleted');
    return old;
  end if;
  return null;
end;
$$;

-- Reset claim_approved when claim is released
create or replace function public.sfr_unclaim_listing(p_listing_id uuid)
returns public.sfr_listings language plpgsql security definer set search_path = public as $$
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
  set status = 'available', claimed_by = null, claimed_at = null, claim_approved = false
  where id = p_listing_id returning * into v_listing;
  return v_listing;
end;
$$;

-- 9. Storage Bucket: sfr-photos (public read, auth upload 5MB, owner/admin delete)
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('sfr-photos', 'sfr-photos', true, 5242880, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

drop policy if exists "sfr_photos_public_read" on storage.objects;
create policy "sfr_photos_public_read" on storage.objects
  for select using (bucket_id = 'sfr-photos');

drop policy if exists "sfr_photos_auth_upload_v3" on storage.objects;
create policy "sfr_photos_auth_upload_v3" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'sfr-photos' and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists "sfr_photos_owner_admin_delete" on storage.objects;
create policy "sfr_photos_owner_admin_delete" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'sfr-photos'
    and ((storage.foldername(name))[1] = (select auth.uid())::text or public.is_sfr_admin())
  );

-- 10. Realtime for sfr_notifications
do $$ begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'sfr_notifications'
  ) then
    alter publication supabase_realtime add table public.sfr_notifications;
  end if;
end $$;
