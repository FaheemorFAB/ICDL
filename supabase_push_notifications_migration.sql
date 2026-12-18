-- ============================================================================
-- ICDL CLOSED-APP WEB PUSH SUBSCRIPTIONS & REMINDER DISPATCH (PURELY ADDITIVE)
-- ============================================================================
-- Safe for live production databases:
--   - Does NOT drop, alter, or overwrite any existing tables or user rows.
--   - Adds public.push_subscriptions, public.push_dispatch_log,
--     public.push_worker_config (locked via RLS), and SECURITY DEFINER RPCs
--     for closed-app PWA & Chrome/Safari Web Push class reminders.
-- ============================================================================

-- 1. DEVICE WEB PUSH SUBSCRIPTIONS
create table if not exists public.push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  role text not null default 'teacher',
  provider text not null default 'webpush',
  endpoint text not null unique,
  device_token text,
  p256dh text,
  auth text,
  platform text not null default 'web',
  user_agent text,
  timezone text not null default 'Asia/Kolkata',
  enabled boolean not null default true,
  last_seen_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.push_subscriptions
  add column if not exists provider text not null default 'webpush';
alter table public.push_subscriptions
  add column if not exists device_token text;
alter table public.push_subscriptions
  alter column p256dh drop not null;
alter table public.push_subscriptions
  alter column auth drop not null;

do $$ begin
  alter table public.push_subscriptions
    add constraint push_subscriptions_provider_check
    check (provider in ('webpush', 'fcm', 'hms', 'apns'));
exception when duplicate_object then null;
end $$;

create index if not exists idx_push_subscriptions_user_enabled
  on public.push_subscriptions(user_id, enabled);

alter table public.push_subscriptions enable row level security;

drop policy if exists "Users view own push subscriptions" on public.push_subscriptions;
create policy "Users view own push subscriptions"
  on public.push_subscriptions for select to authenticated
  using (user_id = auth.uid() or public.is_super_admin());

drop policy if exists "Users update own push subscriptions" on public.push_subscriptions;
create policy "Users update own push subscriptions"
  on public.push_subscriptions for update to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

drop policy if exists "Users delete own push subscriptions" on public.push_subscriptions;
create policy "Users delete own push subscriptions"
  on public.push_subscriptions for delete to authenticated
  using (user_id = auth.uid());

-- 2. DEDUPLICATION LOG SO 5-MIN PUSH CRON NEVER DOUBLE-ALERTS SAME SLOT
create table if not exists public.push_dispatch_log (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  timetable_entry_id uuid not null references public.timetable_schedules(id) on delete cascade,
  reminder_date date not null,
  reminder_type text not null,
  sent_at timestamptz not null default now(),
  unique (user_id, timetable_entry_id, reminder_date, reminder_type)
);

alter table public.push_dispatch_log
  drop constraint if exists push_dispatch_log_reminder_type_check;
alter table public.push_dispatch_log
  add constraint push_dispatch_log_reminder_type_check
  check (reminder_type in ('checkin', 'checkout_open', 'checkout', 'checkout_flagged'));

alter table public.push_dispatch_log enable row level security;

-- 3. LOCKED WORKER SECRET CONFIG (NO PUBLIC/AUTHENTICATED RLS POLICIES)
create table if not exists public.push_worker_config (
  id integer primary key check (id = 1),
  cron_secret text not null,
  updated_at timestamptz not null default now()
);

alter table public.push_worker_config enable row level security;

insert into public.push_worker_config (id, cron_secret)
values (1, 'a012bb68cf9a232f11e1ca20f2fe5b110c54962fec02dc0bbac72fef09f40341')
on conflict (id) do update set
  cron_secret = excluded.cron_secret,
  updated_at = now();

-- 4. AUTHENTICATED SUBSCRIPTION REGISTRATION / DISABLE RPCs
create or replace function public.upsert_push_subscription(
  p_endpoint text,
  p_p256dh text,
  p_auth text,
  p_platform text default 'web',
  p_user_agent text default null,
  p_timezone text default 'Asia/Kolkata'
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_role text;
  v_sub_id uuid;
begin
  if v_uid is null then
    return jsonb_build_object('success', false, 'message', 'Authentication required.');
  end if;

  if coalesce(trim(p_endpoint), '') = '' or
     coalesce(trim(p_p256dh), '') = '' or
     coalesce(trim(p_auth), '') = '' then
    return jsonb_build_object('success', false, 'message', 'Invalid push subscription keys.');
  end if;

  select role::text into v_role
  from public.profiles
  where id = v_uid and is_active = true
  limit 1;

  if v_role is null then
    return jsonb_build_object('success', false, 'message', 'Active profile not found.');
  end if;

  insert into public.push_subscriptions (
    user_id, role, provider, endpoint, device_token, p256dh, auth, platform, user_agent, timezone, enabled, last_seen_at, updated_at
  ) values (
    v_uid,
    v_role,
    'webpush',
    trim(p_endpoint),
    null,
    trim(p_p256dh),
    trim(p_auth),
    coalesce(nullif(trim(p_platform), ''), 'web'),
    nullif(trim(coalesce(p_user_agent, '')), ''),
    coalesce(nullif(trim(p_timezone), ''), 'Asia/Kolkata'),
    true,
    now(),
    now()
  )
  on conflict (endpoint) do update set
    user_id = v_uid,
    role = v_role,
    provider = 'webpush',
    p256dh = excluded.p256dh,
    auth = excluded.auth,
    platform = excluded.platform,
    user_agent = excluded.user_agent,
    timezone = excluded.timezone,
    enabled = true,
    last_seen_at = now(),
    updated_at = now()
  returning id into v_sub_id;

  return jsonb_build_object('success', true, 'subscription_id', v_sub_id);
end;
$$;

create or replace function public.register_native_push_token(
  p_token text,
  p_provider text,
  p_platform text default 'android',
  p_user_agent text default null,
  p_timezone text default 'Asia/Kolkata'
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_role text;
  v_clean_token text := trim(coalesce(p_token, ''));
  v_clean_provider text := lower(trim(coalesce(p_provider, '')));
  v_endpoint text;
  v_sub_id uuid;
begin
  if v_uid is null then
    return jsonb_build_object('success', false, 'message', 'Authentication required.');
  end if;

  if v_clean_token = '' or v_clean_provider not in ('fcm', 'hms', 'apns') then
    return jsonb_build_object('success', false, 'message', 'Invalid native push token or provider.');
  end if;

  select role::text into v_role
  from public.profiles
  where id = v_uid and is_active = true
  limit 1;

  if v_role is null then
    return jsonb_build_object('success', false, 'message', 'Active profile not found.');
  end if;

  v_endpoint := v_clean_provider || '://' || v_clean_token;

  insert into public.push_subscriptions (
    user_id, role, provider, endpoint, device_token, platform, user_agent, timezone, enabled, last_seen_at, updated_at
  ) values (
    v_uid,
    v_role,
    v_clean_provider,
    v_endpoint,
    v_clean_token,
    coalesce(nullif(trim(p_platform), ''), 'android'),
    nullif(trim(coalesce(p_user_agent, '')), ''),
    coalesce(nullif(trim(p_timezone), ''), 'Asia/Kolkata'),
    true,
    now(),
    now()
  )
  on conflict (endpoint) do update set
    user_id = v_uid,
    role = v_role,
    provider = excluded.provider,
    device_token = excluded.device_token,
    platform = excluded.platform,
    user_agent = excluded.user_agent,
    timezone = excluded.timezone,
    enabled = true,
    last_seen_at = now(),
    updated_at = now()
  returning id into v_sub_id;

  return jsonb_build_object('success', true, 'subscription_id', v_sub_id);
end;
$$;

create or replace function public.disable_push_subscription(p_endpoint text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    return jsonb_build_object('success', false, 'message', 'Authentication required.');
  end if;

  update public.push_subscriptions
  set enabled = false, updated_at = now()
  where user_id = v_uid and endpoint = trim(coalesce(p_endpoint, ''));

  return jsonb_build_object('success', true);
end;
$$;

-- 5. SCHEDULED PUSH DISPATCH QUERIES (SECRET-GUARDED FOR NETLIFY CRON)
drop function if exists public.get_due_class_push_jobs(text);

create or replace function public.get_due_class_push_jobs(p_cron_secret text)
returns table (
  subscription_id uuid,
  provider text,
  endpoint text,
  device_token text,
  p256dh text,
  auth text,
  user_id uuid,
  timetable_entry_id uuid,
  reminder_date date,
  reminder_type text,
  subject_name text,
  room text,
  start_time text,
  end_time text,
  title text,
  body text
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_expected text;
  v_local_now timestamp;
  v_today date;
  v_now_mins integer;
  v_isodow integer;
begin
  select cron_secret into v_expected from public.push_worker_config where id = 1;
  if v_expected is null or coalesce(p_cron_secret, '') = '' or p_cron_secret <> v_expected then
    raise exception 'Unauthorized push worker request.' using errcode = '42501';
  end if;

  v_local_now := now() at time zone 'Asia/Kolkata';
  v_today := v_local_now::date;
  v_now_mins := (extract(hour from v_local_now)::integer * 60) + extract(minute from v_local_now)::integer;
  v_isodow := extract(isodow from v_local_now)::integer;

  return query
  with active_teachers as (
    select p.id as teacher_id
    from public.profiles p
    where p.role = 'teacher'
      and p.is_active = true
      and not exists (
        select 1
        from public.teacher_attendance ta
        where ta.teacher_id = p.id
          and ta.date = v_today
          and (ta.status = 'L' or ta.leave_status in ('pending', 'approved'))
      )
  ),
  today_slots as (
    select
      ts.id as entry_id,
      ts.teacher_id,
      ts.subject_name,
      coalesce(nullif(trim(ts.room), ''), 'Campus') as clean_room,
      ts.start_time,
      ts.end_time,
      public.icdl_parse_time_minutes(ts.start_time) as start_mins,
      public.icdl_parse_time_minutes(ts.end_time) as end_mins
    from public.timetable_schedules ts
    join active_teachers atch on atch.teacher_id = ts.teacher_id
    where public.icdl_weekday_matches(ts.day_of_week, v_isodow)
  ),
  due_jobs as (
    -- Pre-class (-15m) Check-In reminders
    select
      s.teacher_id,
      s.entry_id,
      v_today as rem_date,
      'checkin'::text as rem_type,
      s.subject_name,
      s.clean_room as room,
      s.start_time,
      s.end_time,
      'Class Starting in 15m — ' || s.subject_name as notif_title,
      s.start_time || ' - ' || s.end_time || ' · ' || s.clean_room || ' · Open ICDL to Check In at campus.' as notif_body
    from today_slots s
    left join public.class_attendance ca
      on ca.timetable_entry_id = s.entry_id
     and ca.teacher_id = s.teacher_id
     and ca.date = v_today
    where s.start_mins is not null
      and v_now_mins between (s.start_mins - 15) and (s.start_mins - 1)
      and coalesce(ca.status, 'A') not in ('checked_in', 'P', 'L')
      and coalesce(ca.leave_status, 'none') not in ('pending', 'approved')
      and not exists (
        select 1 from public.push_dispatch_log dl
        where dl.user_id = s.teacher_id
          and dl.timetable_entry_id = s.entry_id
          and dl.reminder_date = v_today
          and dl.reminder_type = 'checkin'
      )

    union all

    -- Check-Out Now Open (-10m before class ends)
    select
      s.teacher_id,
      s.entry_id,
      v_today as rem_date,
      'checkout_open'::text as rem_type,
      s.subject_name,
      s.clean_room as room,
      s.start_time,
      s.end_time,
      'Check-Out Open — ' || s.subject_name as notif_title,
      'Check-Out is now open (ends ' || s.end_time || ') · ' || s.clean_room || ' · Tap Check Out on campus.' as notif_body
    from today_slots s
    join public.class_attendance ca
      on ca.timetable_entry_id = s.entry_id
     and ca.teacher_id = s.teacher_id
     and ca.date = v_today
    where s.end_mins is not null
      and v_now_mins between (s.end_mins - 10) and (s.end_mins - 1)
      and ca.status = 'checked_in'
      and ca.check_out_time is null
      and not exists (
        select 1 from public.push_dispatch_log dl
        where dl.user_id = s.teacher_id
          and dl.timetable_entry_id = s.entry_id
          and dl.reminder_date = v_today
          and dl.reminder_type = 'checkout_open'
      )

    union all

    -- Class-End Check-Out reminders (only if teacher checked in and hasn't checked out yet)
    select
      s.teacher_id,
      s.entry_id,
      v_today as rem_date,
      'checkout'::text as rem_type,
      s.subject_name,
      s.clean_room as room,
      s.start_time,
      s.end_time,
      'Class Ending · Check Out — ' || s.subject_name as notif_title,
      'Ends ' || s.end_time || ' · ' || s.clean_room || ' · Open the app on campus to Check Out.' as notif_body
    from today_slots s
    join public.class_attendance ca
      on ca.timetable_entry_id = s.entry_id
     and ca.teacher_id = s.teacher_id
     and ca.date = v_today
    where s.end_mins is not null
      and v_now_mins between s.end_mins and (s.end_mins + 15)
      and ca.status = 'checked_in'
      and ca.check_out_time is null
      and not exists (
        select 1 from public.push_dispatch_log dl
        where dl.user_id = s.teacher_id
          and dl.timetable_entry_id = s.entry_id
          and dl.reminder_date = v_today
          and dl.reminder_type = 'checkout'
      )
  )
  select
    ps.id,
    coalesce(ps.provider, 'webpush'),
    ps.endpoint,
    ps.device_token,
    ps.p256dh,
    ps.auth,
    dj.teacher_id,
    dj.entry_id,
    dj.rem_date,
    dj.rem_type,
    dj.subject_name,
    dj.room,
    dj.start_time,
    dj.end_time,
    dj.notif_title,
    dj.notif_body
  from due_jobs dj
  join public.push_subscriptions ps
    on ps.user_id = dj.teacher_id
   and ps.enabled = true;
end;
$$;

create or replace function public.record_class_push_results(
  p_cron_secret text,
  p_sent jsonb default '[]'::jsonb,
  p_gone_endpoints text[] default '{}'::text[]
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_expected text;
  v_elem jsonb;
  v_inserted integer := 0;
begin
  select cron_secret into v_expected from public.push_worker_config where id = 1;
  if v_expected is null or coalesce(p_cron_secret, '') = '' or p_cron_secret <> v_expected then
    raise exception 'Unauthorized push worker request.' using errcode = '42501';
  end if;

  for v_elem in select value from jsonb_array_elements(coalesce(p_sent, '[]'::jsonb))
  loop
    insert into public.push_dispatch_log (
      user_id, timetable_entry_id, reminder_date, reminder_type
    ) values (
      (v_elem->>'user_id')::uuid,
      (v_elem->>'timetable_entry_id')::uuid,
      (v_elem->>'reminder_date')::date,
      v_elem->>'reminder_type'
    )
    on conflict (user_id, timetable_entry_id, reminder_date, reminder_type) do nothing;
    v_inserted := v_inserted + 1;
  end loop;

  if coalesce(array_length(p_gone_endpoints, 1), 0) > 0 then
    update public.push_subscriptions
    set enabled = false, updated_at = now()
    where endpoint = any(p_gone_endpoints);
  end if;

  return jsonb_build_object('success', true, 'recorded', v_inserted);
end;
$$;

revoke all on function public.upsert_push_subscription(text, text, text, text, text, text) from public, anon;
grant execute on function public.upsert_push_subscription(text, text, text, text, text, text) to authenticated;

revoke all on function public.register_native_push_token(text, text, text, text, text) from public, anon;
grant execute on function public.register_native_push_token(text, text, text, text, text) to authenticated;

revoke all on function public.disable_push_subscription(text) from public, anon;
grant execute on function public.disable_push_subscription(text) to authenticated;

revoke all on function public.get_due_class_push_jobs(text) from public;
grant execute on function public.get_due_class_push_jobs(text) to anon, authenticated;

revoke all on function public.record_class_push_results(text, jsonb, text[]) from public;
grant execute on function public.record_class_push_results(text, jsonb, text[]) to anon, authenticated;
