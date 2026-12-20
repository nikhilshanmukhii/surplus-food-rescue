-- =============================================================================
-- SAVE MEAL v4 — SESSION, SCREEN-TIME & PRESENCE TRACKING
-- Target project: wvcbtaeeplsddnuhtbyb (ise-question-bank)
-- Isolated sfr_* objects ONLY. Zero overlap with study_notes / study_progress.
-- =============================================================================

create table if not exists public.sfr_user_sessions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  user_name text,
  user_email text,
  user_role text,
  app_opened_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  app_exited_at timestamptz,
  active_screen_seconds int not null default 0 check (active_screen_seconds >= 0),
  total_stay_seconds int not null default 0 check (total_stay_seconds >= 0),
  exit_reason text not null default 'active' check (exit_reason in ('active', 'sign_out', 'tab_close')),
  device_type text not null default 'Desktop',
  last_route text
);

create index if not exists idx_sfr_sessions_user_open on public.sfr_user_sessions(user_id, app_opened_at desc);
create index if not exists idx_sfr_sessions_presence on public.sfr_user_sessions(app_exited_at, last_seen_at desc);

alter table public.sfr_user_sessions enable row level security;
revoke all on public.sfr_user_sessions from anon;
revoke delete, truncate on public.sfr_user_sessions from authenticated;
grant select, insert, update on public.sfr_user_sessions to authenticated;

drop policy if exists "sfr_sessions_select_own_or_admin" on public.sfr_user_sessions;
create policy "sfr_sessions_select_own_or_admin" on public.sfr_user_sessions
  for select to authenticated
  using (user_id = (select auth.uid()) or public.is_sfr_admin());

drop policy if exists "sfr_sessions_insert_own" on public.sfr_user_sessions;
create policy "sfr_sessions_insert_own" on public.sfr_user_sessions
  for insert to authenticated
  with check (user_id = (select auth.uid()));

drop policy if exists "sfr_sessions_update_own" on public.sfr_user_sessions;
create policy "sfr_sessions_update_own" on public.sfr_user_sessions
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

-- Allow login / logout actions in sfr_activity_log
alter table public.sfr_activity_log drop constraint if exists sfr_activity_log_action_check;
alter table public.sfr_activity_log add constraint sfr_activity_log_action_check check (action in (
  'posted', 'claimed', 'unclaimed', 'handover_confirmed',
  'picked_up', 'cancelled', 'soft_deleted', 'restored',
  'permanently_deleted', 'login', 'logout'
));

-- Auto-log login / logout in sfr_activity_log
create or replace function public.sfr_after_session_audit()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    insert into public.sfr_activity_log (actor_id, actor_name, actor_role, action, details)
    values (
      new.user_id,
      coalesce(nullif(new.user_name, ''), nullif(split_part(coalesce(new.user_email, ''), '@', 1), ''), 'User'),
      coalesce(new.user_role, 'user'),
      'login',
      'App opened on ' || coalesce(new.device_type, 'Desktop') || coalesce(' (' || new.last_route || ')', '')
    );
    return new;
  elsif tg_op = 'UPDATE' then
    if old.app_exited_at is null and new.app_exited_at is not null then
      insert into public.sfr_activity_log (actor_id, actor_name, actor_role, action, details)
      values (
        new.user_id,
        coalesce(nullif(new.user_name, ''), nullif(split_part(coalesce(new.user_email, ''), '@', 1), ''), 'User'),
        coalesce(new.user_role, 'user'),
        'logout',
        'Exited (' || new.exit_reason || ') · Active ' || new.active_screen_seconds || 's / Stay ' || new.total_stay_seconds || 's'
      );
    end if;
    return new;
  end if;
  return null;
end;
$$;

drop trigger if exists trg_sfr_after_session_audit on public.sfr_user_sessions;
create trigger trg_sfr_after_session_audit
  after insert or update on public.sfr_user_sessions
  for each row execute function public.sfr_after_session_audit();

-- Realtime publication
do $$ begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'sfr_user_sessions'
  ) then
    alter publication supabase_realtime add table public.sfr_user_sessions;
  end if;
end $$;
