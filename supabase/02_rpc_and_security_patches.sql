-- =============================================================================
-- SURPLUS FOOD RESCUE — SECURITY PATCHES, RPCs, STORAGE & REALTIME
-- Run AFTER supabase/schema.sql (idempotent)
-- =============================================================================

-- 1. Prevent privilege escalation on public.profiles
-- Regular users can update full_name, phone, org_name, NOT role or is_suspended.
create or replace function public.trg_protect_profile_privileges()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and not public.is_food_admin() then
    if new.role is distinct from old.role then
      raise exception 'Only administrators may change account roles.';
    end if;
    if new.is_suspended is distinct from old.is_suspended then
      raise exception 'Only administrators may change suspension status.';
    end if;
    if new.email is distinct from old.email then
      raise exception 'Email cannot be changed directly.';
    end if;
  end if;
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists trg_protect_profile_privileges on public.profiles;
create trigger trg_protect_profile_privileges
  before update on public.profiles
  for each row execute function public.trg_protect_profile_privileges();

-- 2. Upgrade reserve_food_listing: check suspension, optional pickup_slot, write notifications
create or replace function public.reserve_food_listing(
  p_listing_id uuid,
  p_servings int default 1,
  p_pickup_slot text default null
)
returns public.food_reservations
language plpgsql security definer set search_path = public as $$
declare
  v_listing public.food_listings;
  v_is_suspended boolean;
  v_active_res int;
  v_code text;
  v_res public.food_reservations;
begin
  if auth.uid() is null then raise exception 'Authentication required.'; end if;

  select is_suspended into v_is_suspended from public.profiles where id = auth.uid();
  if coalesce(v_is_suspended, false) then
    raise exception 'Your account is suspended. Contact an administrator.';
  end if;

  if p_servings < 1 or p_servings > 10 then
    raise exception 'Reserve between 1 and 10 servings.';
  end if;

  select count(*) into v_active_res from public.food_reservations
  where user_id = auth.uid() and status = 'RESERVED';
  if v_active_res >= 5 then
    raise exception 'Maximum 5 active pickups allowed at once.';
  end if;

  select * into v_listing from public.food_listings where id = p_listing_id for update;
  if not found then raise exception 'Food listing not found.'; end if;
  if v_listing.status <> 'ACTIVE' or v_listing.expires_at <= now() then
    raise exception 'This food listing is no longer available.';
  end if;
  if v_listing.servings_left < p_servings then
    raise exception 'Not enough servings left (% remaining).', v_listing.servings_left;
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

  insert into public.notifications (user_id, title, body)
  values (
    auth.uid(),
    'Pickup code ' || v_code,
    'Reserved ' || p_servings || ' serving(s) of ' || v_listing.title ||
      coalesce(' · Slot: ' || p_pickup_slot, '') || ' at ' || v_listing.pickup_location || '.'
  );

  if v_listing.donor_id <> auth.uid() then
    insert into public.notifications (user_id, title, body)
    values (
      v_listing.donor_id,
      'New claim on your listing',
      p_servings || ' serving(s) of ' || v_listing.title || ' reserved (code ' || v_code || ').'
    );
  end if;

  insert into public.audit_logs (actor_id, action, target_ref, details)
  values (auth.uid(), 'RESERVE_FOOD', v_listing.listing_ref, 'Code ' || v_code || ' · qty ' || p_servings);

  return v_res;
end;
$$;

-- 3. Mark reservation collected
create or replace function public.mark_reservation_collected(p_reservation_id uuid)
returns public.food_reservations
language plpgsql security definer set search_path = public as $$
declare
  v_res public.food_reservations;
  v_listing public.food_listings;
begin
  if auth.uid() is null then raise exception 'Authentication required.'; end if;

  select * into v_res from public.food_reservations where id = p_reservation_id for update;
  if not found then raise exception 'Reservation not found.'; end if;

  select * into v_listing from public.food_listings where id = v_res.listing_id;

  if v_res.user_id <> auth.uid() and v_listing.donor_id <> auth.uid() and not public.is_food_admin() then
    raise exception 'Not authorized to update this pickup.';
  end if;

  if v_res.status <> 'RESERVED' then
    return v_res;
  end if;

  update public.food_reservations
  set status = 'PICKED_UP', picked_up_at = now()
  where id = p_reservation_id
  returning * into v_res;

  insert into public.audit_logs (actor_id, action, target_ref, details)
  values (auth.uid(), 'MARK_COLLECTED', v_res.pickup_code, 'Collected ' || v_res.servings_reserved || ' serving(s)');

  return v_res;
end;
$$;

-- 4. Cancel reservation & restore servings
create or replace function public.cancel_reservation(p_reservation_id uuid)
returns public.food_reservations
language plpgsql security definer set search_path = public as $$
declare
  v_res public.food_reservations;
begin
  if auth.uid() is null then raise exception 'Authentication required.'; end if;

  select * into v_res from public.food_reservations where id = p_reservation_id for update;
  if not found then raise exception 'Reservation not found.'; end if;

  if v_res.user_id <> auth.uid() and not public.is_food_admin() then
    raise exception 'Not authorized to cancel this reservation.';
  end if;

  if v_res.status <> 'RESERVED' then
    raise exception 'Only active reservations can be cancelled.';
  end if;

  update public.food_reservations
  set status = 'CANCELLED'
  where id = p_reservation_id
  returning * into v_res;

  update public.food_listings
  set servings_left = servings_left + v_res.servings_reserved,
      status = case when status = 'CLAIMED_OUT' and expires_at > now() then 'ACTIVE' else status end,
      updated_at = now()
  where id = v_res.listing_id;

  insert into public.audit_logs (actor_id, action, target_ref, details)
  values (auth.uid(), 'CANCEL_RESERVATION', v_res.pickup_code, 'Restored ' || v_res.servings_reserved || ' serving(s)');

  return v_res;
end;
$$;

-- 5. Admin RPC: Suspend / Unblock user
create or replace function public.admin_set_user_suspended(p_user_id uuid, p_suspended boolean)
returns public.profiles
language plpgsql security definer set search_path = public as $$
declare
  v_profile public.profiles;
begin
  if not public.is_food_admin() then raise exception 'Admin access required.'; end if;
  if p_user_id = auth.uid() then raise exception 'You cannot suspend your own account.'; end if;

  update public.profiles
  set is_suspended = p_suspended, updated_at = now()
  where id = p_user_id
  returning * into v_profile;

  if not found then raise exception 'User not found.'; end if;

  insert into public.audit_logs (actor_id, action, target_ref, details)
  values (
    auth.uid(),
    case when p_suspended then 'USER_BLOCKED' else 'USER_UNBLOCKED' end,
    v_profile.email,
    'Status updated by admin'
  );

  return v_profile;
end;
$$;

-- 6. Admin RPC: Approve / Reject / Soft-Delete / Restore listing
create or replace function public.admin_set_listing_status(
  p_listing_id uuid,
  p_status text,
  p_reason text default null
)
returns public.food_listings
language plpgsql security definer set search_path = public as $$
declare
  v_listing public.food_listings;
begin
  if not public.is_food_admin() then raise exception 'Admin access required.'; end if;
  if p_status not in ('PENDING_APPROVAL', 'ACTIVE', 'REJECTED', 'DELETED') then
    raise exception 'Invalid listing status.';
  end if;

  update public.food_listings
  set status = p_status,
      deleted_at = case when p_status = 'DELETED' then now() else null end,
      updated_at = now()
  where id = p_listing_id
  returning * into v_listing;

  if not found then raise exception 'Listing not found.'; end if;

  insert into public.notifications (user_id, title, body)
  values (
    v_listing.donor_id,
    'Listing ' || replace(initcap(lower(p_status)), '_', ' '),
    v_listing.title || coalesce(' — ' || p_reason, '')
  );

  insert into public.audit_logs (actor_id, action, target_ref, details)
  values (auth.uid(), 'LISTING_' || p_status, v_listing.listing_ref, coalesce(p_reason, 'Updated by admin'));

  return v_listing;
end;
$$;

-- 7. Explicit execute grants (authenticated only)
revoke all on function public.reserve_food_listing(uuid, int, text) from public, anon;
revoke all on function public.mark_reservation_collected(uuid) from public, anon;
revoke all on function public.cancel_reservation(uuid) from public, anon;
revoke all on function public.admin_set_user_suspended(uuid, boolean) from public, anon;
revoke all on function public.admin_set_listing_status(uuid, text, text) from public, anon;

grant execute on function public.reserve_food_listing(uuid, int, text) to authenticated;
grant execute on function public.mark_reservation_collected(uuid) to authenticated;
grant execute on function public.cancel_reservation(uuid) to authenticated;
grant execute on function public.admin_set_user_suspended(uuid, boolean) to authenticated;
grant execute on function public.admin_set_listing_status(uuid, text, text) to authenticated;

-- 8. Private Storage Bucket: food-photos
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('food-photos', 'food-photos', false, 5242880, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

drop policy if exists "food_photos_auth_upload" on storage.objects;
create policy "food_photos_auth_upload" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'food-photos' and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "food_photos_auth_read" on storage.objects;
create policy "food_photos_auth_read" on storage.objects
  for select to authenticated
  using (bucket_id = 'food-photos');

-- 9. Realtime publication
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'food_listings'
  ) then
    alter publication supabase_realtime add table public.food_listings;
  end if;
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'food_reservations'
  ) then
    alter publication supabase_realtime add table public.food_reservations;
  end if;
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'notifications'
  ) then
    alter publication supabase_realtime add table public.notifications;
  end if;
end $$;
