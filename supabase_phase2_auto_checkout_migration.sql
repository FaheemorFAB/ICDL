-- ============================================================================
-- ICDL PHASE 2: CAMPUS AUTO CHECK-OUT, MOCK GPS GUARD & DEVICE TOKEN RPCS
-- ============================================================================
-- Purely additive & idempotent on top of Phase 1:
--   - Adds public.device_checkout_tokens (SHA-256 hashed secrets for Android
--     closed-app post-end verification so expired 1h JWTs never block checkout).
--   - Extends teacher_class_action with optional p_verification_method and
--     p_is_mocked guard; enforces actual verification time (never scheduled end)
--     and requires now >= end_time for auto_campus_checkout.
--   - Adds register_auto_checkout_token + auto_campus_checkout_device RPCs.
-- ============================================================================

-- 1. HASHED DEVICE TOKENS FOR CLOSED-APP AUTO CHECK-OUT
create table if not exists public.device_checkout_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  token_hash text not null unique,
  platform text not null default 'android',
  created_at timestamptz not null default now(),
  last_used_at timestamptz
);

create index if not exists idx_device_checkout_tokens_user
  on public.device_checkout_tokens(user_id, created_at desc);

alter table public.device_checkout_tokens enable row level security;

create or replace function public.register_auto_checkout_token(
  p_token_hash text,
  p_platform text default 'android'
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_clean_hash text := lower(trim(coalesce(p_token_hash, '')));
  v_clean_platform text := lower(left(trim(coalesce(p_platform, 'android')), 24));
begin
  if v_user_id is null then
    return jsonb_build_object('success', false, 'message', 'Authentication required.');
  end if;

  if v_clean_hash !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('success', false, 'message', 'Invalid device token hash format.');
  end if;

  insert into public.device_checkout_tokens (user_id, token_hash, platform)
  values (v_user_id, v_clean_hash, coalesce(nullif(v_clean_platform, ''), 'android'))
  on conflict (token_hash) do update set
    user_id = v_user_id,
    platform = excluded.platform;

  -- Prune stale device tokens beyond 5 most recent per user
  delete from public.device_checkout_tokens
  where user_id = v_user_id
    and id not in (
      select id from public.device_checkout_tokens
      where user_id = v_user_id
      order by created_at desc
      limit 5
    );

  return jsonb_build_object('success', true);
end;
$$;

-- 2. EXTENDED CHECK-IN / CHECK-OUT RPC (MOCK GUARD + AUTO CHECK-OUT SUPPORT)
-- Drop previous 6-arg overload first so single signature remains unambiguous.
drop function if exists public.teacher_class_action(uuid, text, uuid, double precision, double precision, double precision);

create or replace function public.teacher_class_action(
  p_timetable_entry_id uuid,
  p_action text,
  p_campus_id uuid default null,
  p_lat double precision default null,
  p_lng double precision default null,
  p_accuracy_meters double precision default null,
  p_verification_method text default 'manual_geofence',
  p_is_mocked boolean default false
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_action text := upper(trim(coalesce(p_action, '')));
  v_method text := lower(trim(coalesce(nullif(p_verification_method, ''), 'manual_geofence')));
  v_local_now timestamp := now() at time zone 'Asia/Kolkata';
  v_today date := v_local_now::date;
  v_isodow integer := extract(isodow from v_today)::integer;
  v_now_mins integer := (extract(hour from v_local_now)::integer * 60) + extract(minute from v_local_now)::integer;
  v_tt public.timetable_schedules%rowtype;
  v_existing public.class_attendance%rowtype;
  v_campus_id uuid;
  v_inside boolean;
  v_distance double precision;
  v_radius double precision;
  v_start_mins integer;
  v_end_mins integer;
  v_checkin_open_mins integer;
  v_checkin_close_mins integer;
  v_checkout_open_mins integer;
  v_checkout_close_mins integer;
  v_arrival_state text;
  v_record_id uuid;
  v_verified_at timestamptz := now();
begin
  if v_user_id is null then
    return jsonb_build_object('success', false, 'code', 'error', 'message', 'Authentication session expired. Please sign in again.');
  end if;

  if v_action not in ('CHECK_IN', 'CHECK_OUT') then
    return jsonb_build_object('success', false, 'code', 'error', 'message', 'Unsupported class action.');
  end if;

  if v_method not in ('manual_geofence', 'auto_campus_checkout') then
    return jsonb_build_object('success', false, 'code', 'error', 'message', 'Unsupported verification method.');
  end if;

  if coalesce(p_is_mocked, false) then
    return jsonb_build_object(
      'success', false,
      'code', 'mock_location_rejected',
      'message', 'Mock or simulated GPS location detected. Disable mock location apps to verify attendance.'
    );
  end if;

  if not exists (select 1 from public.profiles where id = v_user_id and is_active = true) then
    return jsonb_build_object('success', false, 'code', 'error', 'message', 'Faculty account is inactive.');
  end if;

  select * into v_tt
  from public.timetable_schedules
  where id = p_timetable_entry_id and teacher_id = v_user_id;

  if not found then
    return jsonb_build_object('success', false, 'code', 'not_found', 'message', 'Assigned class schedule not found.');
  end if;

  if not public.icdl_weekday_matches(v_tt.day_of_week, v_isodow) then
    return jsonb_build_object('success', false, 'code', 'wrong_day', 'message', 'This class is not scheduled for today.');
  end if;

  v_start_mins := public.icdl_parse_time_minutes(v_tt.start_time);
  v_end_mins := public.icdl_parse_time_minutes(v_tt.end_time);
  if v_start_mins is null or v_end_mins is null then
    return jsonb_build_object('success', false, 'code', 'error', 'message', 'Invalid class schedule times.');
  end if;

  v_checkin_open_mins := greatest(0, v_start_mins - 15);
  v_checkin_close_mins := least(v_start_mins + 15, v_end_mins - 11);
  v_checkout_open_mins := greatest(0, v_end_mins - 10);
  v_checkout_close_mins := least(1439, v_end_mins + 30);

  if exists (
    select 1 from public.teacher_attendance
    where teacher_id = v_user_id
      and date = v_today
      and (is_admin_override = true or status = 'L')
  ) then
    return jsonb_build_object('success', false, 'locked', true, 'code', 'locked', 'message', 'Attendance for today is locked or on approved leave.');
  end if;

  select * into v_existing
  from public.class_attendance
  where timetable_entry_id = p_timetable_entry_id
    and teacher_id = v_user_id
    and date = v_today;

  if found and (v_existing.is_admin_override = true or v_existing.status = 'L') then
    return jsonb_build_object('success', false, 'locked', true, 'code', 'locked', 'message', 'Class attendance is locked by Super Admin override.');
  end if;

  if p_lat is null or p_lng is null or p_lat < -90 or p_lat > 90 or p_lng < -180 or p_lng > 180 then
    return jsonb_build_object('success', false, 'code', 'location_unavailable', 'message', 'Invalid GPS coordinates.');
  end if;

  v_campus_id := p_campus_id;
  if v_campus_id is null then
    select id into v_campus_id from public.campuses where is_active = true order by created_at desc limit 1;
  end if;

  select is_inside, distance_meters, radius_meters
  into v_inside, v_distance, v_radius
  from public.check_campus_proximity(v_campus_id, p_lat, p_lng);

  if p_accuracy_meters is not null and p_accuracy_meters > greatest(80.0, coalesce(v_radius, 100.0) * 1.5) then
    return jsonb_build_object(
      'success', false,
      'code', 'poor_accuracy',
      'message', 'GPS accuracy is too coarse. Step near an open area and try again.',
      'accuracy_meters', p_accuracy_meters
    );
  end if;

  if not v_inside then
    return jsonb_build_object(
      'success', false,
      'code', 'not_on_campus',
      'message', 'Outside campus boundary. Ensure Precise Location is active and retry.',
      'distance_meters', v_distance,
      'accuracy_meters', p_accuracy_meters
    );
  end if;

  if v_action = 'CHECK_IN' then
    if v_method <> 'manual_geofence' then
      return jsonb_build_object('success', false, 'code', 'error', 'message', 'Auto campus mode applies only to Check-Out.');
    end if;

    if v_existing.id is not null then
      if v_existing.status = 'P' then
        return jsonb_build_object('success', false, 'code', 'already_completed', 'message', 'Class already marked Present.');
      end if;
      if v_existing.status = 'checked_in' then
        return jsonb_build_object(
          'success', true,
          'code', 'already_checked_in',
          'status', 'checked_in',
          'attendance_id', v_existing.id,
          'check_in_time', v_existing.check_in_time,
          'message', 'Already checked in. Remember to Check Out when class ends.'
        );
      end if;
    end if;

    if v_now_mins < v_checkin_open_mins then
      return jsonb_build_object('success', false, 'code', 'outside_window', 'message', 'Check-In opens 15 minutes before class starts.');
    end if;

    if v_now_mins > v_checkin_close_mins then
      return jsonb_build_object('success', false, 'code', 'window_closed', 'message', 'Check-In cutoff (+15m after start) has passed. Contact Super Admin if needed.');
    end if;

    v_arrival_state := case when v_now_mins > (v_start_mins + 5) then 'late' else 'on_time' end;

    insert into public.class_attendance (
      timetable_entry_id, teacher_id, campus_id, subject_name, room, date,
      scheduled_start, scheduled_end, scheduled_start_minutes, scheduled_end_minutes,
      status, arrival_status, check_in_time, check_in_lat, check_in_lng,
      check_in_distance_meters, check_in_accuracy_meters, verification_method,
      is_flagged, flagged_at, flagged_reason, flag_notified_at, updated_at
    ) values (
      p_timetable_entry_id, v_user_id, v_campus_id, v_tt.subject_name, v_tt.room, v_today,
      v_tt.start_time, v_tt.end_time, v_start_mins, v_end_mins,
      'checked_in', v_arrival_state, v_verified_at, p_lat, p_lng,
      v_distance, p_accuracy_meters, 'manual_geofence',
      false, null, null, null, now()
    )
    on conflict (timetable_entry_id, teacher_id, date) do update set
      campus_id = excluded.campus_id,
      subject_name = excluded.subject_name,
      room = excluded.room,
      scheduled_start = excluded.scheduled_start,
      scheduled_end = excluded.scheduled_end,
      scheduled_start_minutes = excluded.scheduled_start_minutes,
      scheduled_end_minutes = excluded.scheduled_end_minutes,
      status = 'checked_in',
      arrival_status = excluded.arrival_status,
      check_in_time = v_verified_at,
      check_in_lat = p_lat,
      check_in_lng = p_lng,
      check_in_distance_meters = v_distance,
      check_in_accuracy_meters = p_accuracy_meters,
      verification_method = 'manual_geofence',
      is_flagged = false,
      flagged_at = null,
      flagged_reason = null,
      flag_notified_at = null,
      updated_at = now()
    returning id into v_record_id;

    return jsonb_build_object(
      'success', true,
      'code', 'checked_in',
      'status', 'checked_in',
      'arrival_status', v_arrival_state,
      'attendance_id', v_record_id,
      'check_in_time', v_verified_at,
      'distance_meters', v_distance,
      'accuracy_meters', p_accuracy_meters,
      'message', case
        when v_arrival_state = 'late'
          then 'Checked in (Late). Remember to Check Out at class end to mark Present.'
        else 'Checked in! Remember to Check Out at class end to mark Present.'
      end
    );
  end if;

  -- CHECK_OUT branch: requires existing checked_in row
  if v_existing.id is null or (v_existing.status <> 'checked_in' and v_existing.status <> 'P') then
    return jsonb_build_object('success', false, 'code', 'not_checked_in', 'message', 'Check In first before checking out of this class.');
  end if;

  if v_existing.status = 'P' then
    return jsonb_build_object(
      'success', true,
      'code', 'already_completed',
      'status', 'P',
      'attendance_id', v_existing.id,
      'check_in_time', v_existing.check_in_time,
      'check_out_time', v_existing.check_out_time,
      'verification_method', v_existing.verification_method,
      'message', 'Class already completed and marked Present.'
    );
  end if;

  if v_method = 'auto_campus_checkout' then
    if v_now_mins < v_end_mins then
      return jsonb_build_object('success', false, 'code', 'outside_window', 'message', 'Auto Check-Out runs once scheduled shift end time is reached.');
    end if;
  elsif v_now_mins < v_checkout_open_mins then
    return jsonb_build_object('success', false, 'code', 'outside_window', 'message', 'Check-Out opens 10 minutes before class ends.');
  end if;

  if v_now_mins > v_checkout_close_mins then
    return jsonb_build_object('success', false, 'code', 'window_closed', 'message', 'Class Check-Out deadline (30m after shift end) passed and shift is flagged. Contact Super Admin.');
  end if;

  -- Always record actual verification timestamp (now()), never scheduled_end
  update public.class_attendance
  set status = 'P',
      check_out_time = v_verified_at,
      check_out_lat = p_lat,
      check_out_lng = p_lng,
      check_out_distance_meters = v_distance,
      check_out_accuracy_meters = p_accuracy_meters,
      verification_method = v_method,
      is_flagged = false,
      flagged_at = null,
      flagged_reason = null,
      flag_notified_at = null,
      updated_at = now()
  where id = v_existing.id
  returning id into v_record_id;

  return jsonb_build_object(
    'success', true,
    'code', 'checked_out',
    'status', 'P',
    'attendance_id', v_record_id,
    'check_out_time', v_verified_at,
    'distance_meters', v_distance,
    'accuracy_meters', p_accuracy_meters,
    'verification_method', v_method,
    'message', case
      when v_method = 'auto_campus_checkout'
        then 'Auto checked out at campus! Class marked Present.'
      else 'Checked out! Class marked Present.'
    end
  );
end;
$$;

-- 3. DEVICE-TOKEN AUTO CHECK-OUT RPC FOR CLOSED-APP ANDROID POST-END ALARMS
create or replace function public.auto_campus_checkout_device(
  p_teacher_id uuid,
  p_timetable_entry_id uuid,
  p_token_hash text,
  p_lat double precision,
  p_lng double precision,
  p_accuracy_meters double precision default null,
  p_is_mocked boolean default false,
  p_cron_secret text default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_expected text;
  v_clean_hash text := lower(trim(coalesce(p_token_hash, '')));
  v_token_id uuid;
  v_local_now timestamp := now() at time zone 'Asia/Kolkata';
  v_today date := v_local_now::date;
  v_now_mins integer := (extract(hour from v_local_now)::integer * 60) + extract(minute from v_local_now)::integer;
  v_existing public.class_attendance%rowtype;
  v_campus_id uuid;
  v_inside boolean;
  v_distance double precision;
  v_radius double precision;
  v_verified_at timestamptz := now();
begin
  if auth.role() <> 'service_role'
     and session_user not in ('postgres', 'supabase_admin', 'service_role') then
    select cron_secret into v_expected from public.push_worker_config where id = 1;
    if v_expected is null or coalesce(p_cron_secret, '') = '' or p_cron_secret <> v_expected then
      raise exception 'Unauthorized auto-checkout request.' using errcode = '42501';
    end if;
  end if;

  if coalesce(p_is_mocked, false) then
    return jsonb_build_object(
      'success', false,
      'code', 'mock_location_rejected',
      'message', 'Mock GPS detected.'
    );
  end if;

  if v_clean_hash !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('success', false, 'code', 'unauthorized', 'message', 'Invalid device token.');
  end if;

  select id into v_token_id
  from public.device_checkout_tokens
  where user_id = p_teacher_id
    and token_hash = v_clean_hash;

  if not found then
    return jsonb_build_object('success', false, 'code', 'unauthorized', 'message', 'Unregistered device token.');
  end if;

  if not exists (select 1 from public.profiles where id = p_teacher_id and is_active = true) then
    return jsonb_build_object('success', false, 'code', 'inactive', 'message', 'Account is inactive.');
  end if;

  if p_lat is null or p_lng is null or p_lat < -90 or p_lat > 90 or p_lng < -180 or p_lng > 180 then
    return jsonb_build_object('success', false, 'code', 'location_unavailable', 'message', 'Invalid GPS coordinates.');
  end if;

  select * into v_existing
  from public.class_attendance
  where timetable_entry_id = p_timetable_entry_id
    and teacher_id = p_teacher_id
    and date = v_today
  for update;

  if not found then
    return jsonb_build_object('success', false, 'code', 'not_checked_in', 'message', 'No checked-in record found today.');
  end if;

  if v_existing.is_admin_override or v_existing.status = 'L' then
    return jsonb_build_object('success', false, 'code', 'locked', 'message', 'Attendance locked by admin override or leave.');
  end if;

  if v_existing.status = 'P' then
    return jsonb_build_object(
      'success', true,
      'code', 'already_completed',
      'status', 'P',
      'check_out_time', v_existing.check_out_time,
      'verification_method', v_existing.verification_method
    );
  end if;

  if v_existing.status <> 'checked_in' or v_existing.check_out_time is not null then
    return jsonb_build_object('success', false, 'code', 'not_eligible', 'status', v_existing.status);
  end if;

  if v_now_mins < v_existing.scheduled_end_minutes then
    return jsonb_build_object('success', false, 'code', 'outside_window', 'message', 'Shift has not ended yet.');
  end if;

  if v_now_mins > least(1439, v_existing.scheduled_end_minutes + 30) then
    return jsonb_build_object('success', false, 'code', 'window_closed', 'message', '30-minute checkout deadline passed.');
  end if;

  v_campus_id := v_existing.campus_id;
  if v_campus_id is null then
    select id into v_campus_id from public.campuses where is_active = true order by created_at desc limit 1;
  end if;

  select is_inside, distance_meters, radius_meters
  into v_inside, v_distance, v_radius
  from public.check_campus_proximity(v_campus_id, p_lat, p_lng);

  if p_accuracy_meters is not null and p_accuracy_meters > greatest(80.0, coalesce(v_radius, 100.0) * 1.5) then
    return jsonb_build_object('success', false, 'code', 'poor_accuracy', 'accuracy_meters', p_accuracy_meters);
  end if;

  if not v_inside then
    return jsonb_build_object(
      'success', false,
      'code', 'not_on_campus',
      'distance_meters', v_distance,
      'accuracy_meters', p_accuracy_meters
    );
  end if;

  update public.class_attendance
  set status = 'P',
      check_out_time = v_verified_at,
      check_out_lat = p_lat,
      check_out_lng = p_lng,
      check_out_distance_meters = v_distance,
      check_out_accuracy_meters = p_accuracy_meters,
      verification_method = 'auto_campus_checkout',
      is_flagged = false,
      flagged_at = null,
      flagged_reason = null,
      flag_notified_at = null,
      updated_at = now()
  where id = v_existing.id;

  update public.device_checkout_tokens
  set last_used_at = now()
  where id = v_token_id;

  return jsonb_build_object(
    'success', true,
    'code', 'checked_out',
    'status', 'P',
    'attendance_id', v_existing.id,
    'check_out_time', v_verified_at,
    'distance_meters', v_distance,
    'accuracy_meters', p_accuracy_meters,
    'verification_method', 'auto_campus_checkout'
  );
end;
$$;

revoke all on function public.register_auto_checkout_token(text, text) from public, anon;
grant execute on function public.register_auto_checkout_token(text, text) to authenticated;

revoke all on function public.teacher_class_action(uuid, text, uuid, double precision, double precision, double precision, text, boolean) from public, anon;
grant execute on function public.teacher_class_action(uuid, text, uuid, double precision, double precision, double precision, text, boolean) to authenticated;

revoke all on function public.auto_campus_checkout_device(uuid, uuid, text, double precision, double precision, double precision, boolean, text) from public;
grant execute on function public.auto_campus_checkout_device(uuid, uuid, text, double precision, double precision, double precision, boolean, text) to anon, authenticated, service_role;
