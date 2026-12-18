-- ============================================================================
-- ICDL CHECK-IN ONLY SHIFTS (FAJR / ASR / MAGHRIB) & TEACHER/MANAGER BADGES
-- ============================================================================
-- Run this once in Supabase SQL Editor. Safe & idempotent.
-- 1. Adds 'manager' to user_role enum so profiles support:
--      'super_admin' | 'manager' | 'teacher'
-- 2. Updates admin_create_teacher(...) to accept p_role ('teacher' | 'manager')
--    so Super Admin assigns Teacher or Manager badges directly.
-- 3. Updates handle_new_auth_user() to honor manager metadata role.
-- 4. Updates teacher_class_action(...) to Check-In Only per shift (Fajr/Asr/Maghrib):
--      - No Check-Out required.
--      - Strict 10m Haversine campus geofence + anti-mock verification retained.
--      - Window opens 15m before shift start and closes at shift end.
--      - Directly marks status = 'P' (Present) with check_in_time on check-in.
-- 5. Disables overdue check-out flagging (sweep_overdue_class_checkouts -> 0)
--    and updates closed-app background sync/push functions for teacher + manager.
-- ============================================================================

alter type public.user_role add value if not exists 'manager';

-- 1. Update auth auto-provisioning trigger
create or replace function public.handle_new_auth_user()
returns trigger as $$
declare
  v_default_campus uuid := '11111111-1111-1111-1111-111111111111';
  v_meta_role text := lower(trim(coalesce(new.raw_user_meta_data->>'role', '')));
  v_role_text text := 'teacher';
  v_name text;
  v_avatar text;
  v_dept text;
begin
  if lower(new.email) = 'admin@icdl.org' or lower(new.email) = 'superadmin@icdl.org' then
    v_role_text := 'super_admin';
  elsif v_meta_role = 'manager' then
    v_role_text := 'manager';
  end if;

  v_name := coalesce(
    new.raw_user_meta_data->>'full_name',
    new.raw_user_meta_data->>'name',
    split_part(new.email, '@', 1)
  );

  v_dept := new.raw_user_meta_data->>'department';
  v_avatar := new.raw_user_meta_data->>'avatar_url';

  insert into public.profiles (
    id, issued_id, email, full_name, role, campus_id, department, avatar_url, is_active
  ) values (
    new.id,
    nullif(upper(trim(coalesce(new.raw_user_meta_data->>'issued_id', ''))), ''),
    new.email,
    v_name,
    v_role_text::public.user_role,
    v_default_campus,
    v_dept,
    v_avatar,
    true
  )
  on conflict (id) do nothing;

  return new;
end;
$$ language plpgsql security definer set search_path = public;

-- 2. Update admin_create_teacher to support p_role ('teacher' | 'manager')
drop function if exists public.admin_create_teacher(text, text, text, text, text, text[]);
drop function if exists public.admin_create_teacher(text, text, text, text, text, text[], text);

create or replace function public.admin_create_teacher(
  p_email text,
  p_password text,
  p_full_name text,
  p_issued_id text,
  p_department text,
  p_assigned_classes text[],
  p_role text default null
) returns jsonb as $$
declare
  v_admin_role text;
  v_user_id uuid := gen_random_uuid();
  v_clean_email text := lower(trim(p_email));
  v_clean_issued_id text := nullif(upper(trim(coalesce(p_issued_id, ''))), '');
  v_raw_role text := lower(trim(coalesce(p_role, '')));
  v_target_role text := case
    when v_raw_role = 'manager' then 'manager'
    when v_raw_role = 'teacher' then 'teacher'
    else ''
  end;
  v_effective_new_role text := case when v_target_role <> '' then v_target_role else 'teacher' end;
  v_hashed_pw text;
  v_default_campus uuid := '11111111-1111-1111-1111-111111111111';
  v_existing_id uuid;
  v_id_owner uuid;
begin
  select role::text into v_admin_role from public.profiles where id = auth.uid();
  if v_admin_role is distinct from 'super_admin' then
    return jsonb_build_object('success', false, 'message', 'Unauthorized: Only Super Admin can register staff');
  end if;

  if length(trim(coalesce(p_password, ''))) < 8 then
    return jsonb_build_object('success', false, 'message', 'Password must be at least 8 characters long.');
  end if;

  v_hashed_pw := crypt(trim(p_password), gen_salt('bf', 10));
  select id into v_existing_id from auth.users where lower(trim(email)) = v_clean_email limit 1;

  if v_clean_issued_id is not null then
    select id into v_id_owner
    from public.profiles
    where upper(trim(coalesce(issued_id, ''))) = v_clean_issued_id
      and (v_existing_id is null or id <> v_existing_id)
    limit 1;
    if v_id_owner is not null then
      return jsonb_build_object(
        'success', false,
        'message', 'Staff ID ' || v_clean_issued_id || ' already belongs to another account.'
      );
    end if;
  end if;

  if v_existing_id is not null then
    update auth.users
    set encrypted_password = v_hashed_pw,
        email_confirmed_at = coalesce(email_confirmed_at, now()),
        raw_app_meta_data = coalesce(raw_app_meta_data, '{"provider": "email", "providers": ["email"]}'::jsonb),
        confirmation_token = coalesce(confirmation_token, ''),
        email_change = coalesce(email_change, ''),
        email_change_token_new = coalesce(email_change_token_new, ''),
        recovery_token = coalesce(recovery_token, ''),
        updated_at = now()
    where id = v_existing_id;

    if not exists (
      select 1 from auth.identities where user_id = v_existing_id and provider = 'email'
    ) then
      begin
        insert into auth.identities (
          id, user_id, identity_data, provider, provider_id,
          last_sign_in_at, created_at, updated_at
        ) values (
          gen_random_uuid(), v_existing_id,
          jsonb_build_object('sub', v_existing_id::text, 'email', v_clean_email, 'email_verified', true, 'phone_verified', false),
          'email', v_existing_id::text, now(), now(), now()
        );
      exception when others then null;
      end;
    else
      update auth.identities
      set identity_data = coalesce(identity_data, '{}'::jsonb) ||
            jsonb_build_object('sub', v_existing_id::text, 'email', v_clean_email, 'email_verified', true),
          updated_at = now()
      where user_id = v_existing_id and provider = 'email';
    end if;

    insert into public.profiles (
      id, issued_id, email, full_name, role, campus_id, department, assigned_classes, is_active
    ) values (
      v_existing_id,
      nullif(upper(trim(p_issued_id)), ''),
      v_clean_email,
      coalesce(nullif(trim(p_full_name), ''), split_part(v_clean_email, '@', 1)),
      v_effective_new_role::public.user_role,
      v_default_campus,
      nullif(trim(p_department), ''),
      coalesce(p_assigned_classes, '{}'),
      true
    ) on conflict (id) do update set
      email = v_clean_email,
      full_name = coalesce(nullif(trim(p_full_name), ''), profiles.full_name),
      issued_id = coalesce(nullif(upper(trim(p_issued_id)), ''), profiles.issued_id),
      role = case when v_target_role <> '' then v_target_role::public.user_role else profiles.role end,
      department = coalesce(nullif(trim(p_department), ''), profiles.department),
      assigned_classes = case
        when p_assigned_classes is not null and cardinality(p_assigned_classes) > 0 then p_assigned_classes
        else profiles.assigned_classes
      end,
      is_active = true,
      updated_at = now();

    return jsonb_build_object('success', true, 'message', 'Staff account updated successfully', 'user_id', v_existing_id);
  end if;

  insert into auth.users (
    id, instance_id, aud, role, email, encrypted_password,
    email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    confirmation_token, email_change, email_change_token_new, recovery_token
  ) values (
    v_user_id, '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', v_clean_email, v_hashed_pw,
    now(), '{"provider": "email", "providers": ["email"]}'::jsonb,
    jsonb_build_object('full_name', trim(p_full_name), 'role', v_effective_new_role, 'issued_id', nullif(upper(trim(p_issued_id)), '')),
    now(), now(), '', '', '', ''
  );

  begin
    update auth.users
    set email_change_token_current = coalesce(email_change_token_current, ''),
        phone_change = coalesce(phone_change, ''),
        phone_change_token = coalesce(phone_change_token, ''),
        reauthentication_token = coalesce(reauthentication_token, ''),
        is_sso_user = coalesce(is_sso_user, false),
        is_anonymous = coalesce(is_anonymous, false)
    where id = v_user_id;
  exception when undefined_column then null;
  end;

  begin
    insert into auth.identities (
      id, user_id, identity_data, provider, provider_id,
      last_sign_in_at, created_at, updated_at
    ) values (
      gen_random_uuid(), v_user_id,
      jsonb_build_object('sub', v_user_id::text, 'email', v_clean_email, 'email_verified', true, 'phone_verified', false),
      'email', v_user_id::text, now(), now(), now()
    );
  exception when others then null;
  end;

  insert into public.profiles (
    id, issued_id, email, full_name, role, campus_id, department, assigned_classes, is_active
  ) values (
    v_user_id, nullif(upper(trim(p_issued_id)), ''), v_clean_email, trim(p_full_name),
    v_effective_new_role::public.user_role, v_default_campus, trim(p_department), coalesce(p_assigned_classes, '{}'), true
  ) on conflict (id) do update set
    email = excluded.email,
    issued_id = coalesce(excluded.issued_id, profiles.issued_id),
    full_name = excluded.full_name,
    role = excluded.role,
    department = excluded.department,
    assigned_classes = excluded.assigned_classes,
    is_active = true,
    updated_at = now();

  return jsonb_build_object('success', true, 'message', 'Staff account created successfully', 'user_id', v_user_id);
end;
$$ language plpgsql security definer set search_path = public, auth, extensions;

revoke all on function public.admin_create_teacher(text, text, text, text, text, text[], text) from public, anon;
grant execute on function public.admin_create_teacher(text, text, text, text, text, text[], text) to authenticated;

-- 3. Check-in-only shift window rules (opens 15m before start, closes at shift end)
create or replace function public.icdl_shift_window_rules()
returns jsonb
language sql
immutable
as $$
  select jsonb_build_object(
    'check_in_lead_minutes', 15,
    'check_in_on_time_grace_minutes', 15,
    'check_in_only', true
  );
$$;

-- 4. Check-in-only per-shift attendance verification (Fajr 4a-8a, Asr 3p-5:30p, Maghrib 5:30p-8p)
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
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_action text := upper(trim(coalesce(p_action, 'CHECK_IN')));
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
  v_arrival_state text;
  v_record_id uuid;
  v_shifts_marked integer := 0;
  v_shifts_total integer := 0;
  v_first_checkin timestamptz;
begin
  if v_user_id is null then
    return jsonb_build_object('success', false, 'code', 'error', 'message', 'Authentication session expired. Please sign in again.');
  end if;

  if v_action not in ('CHECK_IN', 'CHECK_OUT') then
    return jsonb_build_object('success', false, 'code', 'error', 'message', 'Unsupported shift action.');
  end if;

  if coalesce(p_is_mocked, false) then
    return jsonb_build_object(
      'success', false,
      'code', 'mock_location_rejected',
      'message', 'Mock or simulated GPS location detected. Disable mock location apps to verify attendance.'
    );
  end if;

  if not exists (select 1 from public.profiles where id = v_user_id and is_active = true) then
    return jsonb_build_object('success', false, 'code', 'error', 'message', 'Account is inactive.');
  end if;

  select * into v_tt
  from public.timetable_schedules
  where id = p_timetable_entry_id and teacher_id = v_user_id;

  if not found then
    return jsonb_build_object('success', false, 'code', 'not_found', 'message', 'Assigned shift not found.');
  end if;

  if not public.icdl_weekday_matches(v_tt.day_of_week, v_isodow) then
    return jsonb_build_object('success', false, 'code', 'wrong_day', 'message', 'This shift is not scheduled for today.');
  end if;

  v_start_mins := public.icdl_parse_time_minutes(v_tt.start_time);
  v_end_mins := public.icdl_parse_time_minutes(v_tt.end_time);
  if v_start_mins is null or v_end_mins is null then
    return jsonb_build_object('success', false, 'code', 'error', 'message', 'Invalid shift times.');
  end if;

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
    return jsonb_build_object('success', false, 'locked', true, 'code', 'locked', 'message', 'Shift attendance is locked by Super Admin override.');
  end if;

  if v_existing.id is not null and v_existing.status = 'P' then
    return jsonb_build_object(
      'success', true,
      'code', 'already_completed',
      'status', 'P',
      'attendance_id', v_existing.id,
      'check_in_time', v_existing.check_in_time,
      'message', 'Shift already marked Present.'
    );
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
      'distance_meters', v_distance
    );
  end if;

  if v_now_mins < greatest(0, v_start_mins - 15) then
    return jsonb_build_object('success', false, 'code', 'outside_window', 'message', 'Shift check-in opens 15 minutes before shift starts.');
  end if;

  if v_now_mins > v_end_mins then
    return jsonb_build_object('success', false, 'code', 'window_closed', 'message', 'Shift window has ended. Contact Super Admin if needed.');
  end if;

  v_arrival_state := case when v_now_mins > (v_start_mins + 15) then 'late' else 'on_time' end;

  insert into public.class_attendance (
    timetable_entry_id, teacher_id, campus_id, subject_name, room, date,
    scheduled_start, scheduled_end, scheduled_start_minutes, scheduled_end_minutes,
    status, arrival_status, check_in_time, check_in_lat, check_in_lng,
    check_in_distance_meters, check_in_accuracy_meters, verification_method,
    is_flagged, flagged_at, flagged_reason, flag_notified_at, updated_at
  ) values (
    p_timetable_entry_id, v_user_id, v_campus_id, v_tt.subject_name, v_tt.room, v_today,
    v_tt.start_time, v_tt.end_time, v_start_mins, v_end_mins,
    'P', v_arrival_state, now(), p_lat, p_lng,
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
    status = 'P',
    arrival_status = excluded.arrival_status,
    check_in_time = coalesce(class_attendance.check_in_time, now()),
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

  -- Sync daily teacher_attendance row with fractional shift count
  -- so Daily & Leave Status never stays Absent once any shift is marked.
  select count(distinct key_id)::integer
  into v_shifts_total
  from (
    select ts.id::text as key_id
    from public.timetable_schedules ts
    where ts.teacher_id = v_user_id
      and public.icdl_weekday_matches(ts.day_of_week, v_isodow)
    union
    select coalesce(ca.timetable_entry_id::text, ca.id::text) as key_id
    from public.class_attendance ca
    where ca.teacher_id = v_user_id
      and ca.date = v_today
  ) all_keys;

  select
    count(distinct coalesce(ca.timetable_entry_id::text, ca.id::text))::integer,
    min(ca.check_in_time)
  into v_shifts_marked, v_first_checkin
  from public.class_attendance ca
  where ca.teacher_id = v_user_id
    and ca.date = v_today
    and ca.status in ('P', 'checked_in')
    and coalesce(ca.is_flagged, false) = false;

  v_shifts_total := greatest(v_shifts_total, v_shifts_marked, 1);

  if not exists (
    select 1 from public.teacher_attendance ta
    where ta.teacher_id = v_user_id
      and ta.date = v_today
      and (ta.is_admin_override = true or ta.status = 'L')
  ) then
    insert into public.teacher_attendance (
      teacher_id, campus_id, date, status, leave_status,
      check_in_time, distance_meters, verified_by_geofence, remarks
    ) values (
      v_user_id, v_campus_id, v_today, 'P', 'none',
      coalesce(v_first_checkin, now()), v_distance, true,
      v_shifts_marked || '/' || v_shifts_total || ' shifts marked'
    )
    on conflict (teacher_id, date) do update set
      status = 'P',
      campus_id = excluded.campus_id,
      check_in_time = coalesce(teacher_attendance.check_in_time, excluded.check_in_time),
      distance_meters = coalesce(teacher_attendance.distance_meters, excluded.distance_meters),
      verified_by_geofence = true,
      remarks = v_shifts_marked || '/' || v_shifts_total || ' shifts marked'
    where coalesce(teacher_attendance.is_admin_override, false) = false
      and teacher_attendance.status <> 'L';
  end if;

  return jsonb_build_object(
    'success', true,
    'code', 'checked_in',
    'status', 'P',
    'arrival_status', v_arrival_state,
    'attendance_id', v_record_id,
    'check_in_time', now(),
    'distance_meters', v_distance,
    'shifts_marked', v_shifts_marked,
    'shifts_total', v_shifts_total,
    'message', 'Shift attendance marked Present (' || v_shifts_marked || '/' || v_shifts_total || ').'
  );
end;
$$;

-- 5. Disable automatic overdue checkout flagging (no check-out required)
create or replace function public.sweep_overdue_class_checkouts(p_cron_secret text default null)
returns integer
language plpgsql
security definer
set search_path = public
as $$
begin
  return 0;
end;
$$;

-- 6. Update background event sync for teachers AND managers (check-in only)
create or replace function public.sync_device_background_events(
  p_user_id uuid,
  p_token_hash text,
  p_since_ms bigint default 0,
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
  v_role text;
  v_local_now timestamp := now() at time zone 'Asia/Kolkata';
  v_today date := v_local_now::date;
  v_since timestamptz := case
    when coalesce(p_since_ms, 0) > 0
      then to_timestamp(p_since_ms::double precision / 1000.0)
    else now() - interval '2 hours'
  end;
  v_on_leave_today boolean := false;
  v_timetable jsonb := '[]'::jsonb;
  v_events jsonb := '[]'::jsonb;
begin
  if auth.role() <> 'service_role'
     and session_user not in ('postgres', 'supabase_admin', 'service_role') then
    select cron_secret into v_expected from public.push_worker_config where id = 1;
    if v_expected is null or coalesce(p_cron_secret, '') = '' or p_cron_secret <> v_expected then
      raise exception 'Unauthorized background sync request.' using errcode = '42501';
    end if;
  end if;

  if v_clean_hash !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('success', false, 'code', 'unauthorized', 'message', 'Invalid device token.');
  end if;

  select id into v_token_id
  from public.device_checkout_tokens
  where user_id = p_user_id
    and token_hash = v_clean_hash
  limit 1;

  if not found then
    return jsonb_build_object('success', false, 'code', 'unauthorized', 'message', 'Unregistered device token.');
  end if;

  update public.device_checkout_tokens
  set last_used_at = now()
  where id = v_token_id;

  select role::text into v_role
  from public.profiles
  where id = p_user_id and is_active = true
  limit 1;

  if v_role is null then
    return jsonb_build_object('success', false, 'code', 'inactive', 'message', 'Inactive profile.');
  end if;

  if v_role in ('teacher', 'manager') then
    select exists(
      select 1
      from public.teacher_attendance ta
      where ta.teacher_id = p_user_id
        and ta.date = v_today
        and (ta.status = 'L' or ta.leave_status in ('pending', 'approved'))
    ) into v_on_leave_today;

    select coalesce(jsonb_agg(jsonb_build_object(
      'id', ts.id,
      'subject', ts.subject_name,
      'startTime', ts.start_time,
      'endTime', ts.end_time,
      'room', coalesce(nullif(trim(ts.room), ''), 'Campus'),
      'dayOfWeek', ts.day_of_week,
      'checkedIn', coalesce(ca.status in ('P', 'checked_in'), false),
      'checkedOut', coalesce(ca.status in ('P', 'checked_in'), false)
    )), '[]'::jsonb)
    into v_timetable
    from public.timetable_schedules ts
    left join public.class_attendance ca
      on ca.timetable_entry_id = ts.id
     and ca.teacher_id = ts.teacher_id
     and ca.date = v_today
    where ts.teacher_id = p_user_id;

    select coalesce(jsonb_agg(ev), '[]'::jsonb)
    into v_events
    from (
      select jsonb_build_object(
        'event_key', 'shift_new_' || ts.id::text || '_' || extract(epoch from coalesce(ts.created_at, now()))::bigint::text,
        'title', 'Shift Assigned — ' || ts.subject_name,
        'body', ts.start_time || ' - ' || ts.end_time || ' · ' || coalesce(nullif(trim(ts.room), ''), 'Campus') || ' (' || ts.day_of_week || ')',
        'channel', 'icdl_class_assignments'
      ) as ev
      from public.timetable_schedules ts
      where ts.teacher_id = p_user_id
        and coalesce(ts.created_at, now()) > v_since

      union all

      select jsonb_build_object(
        'event_key', 'leave_' || ta.id::text || '_' || ta.leave_status,
        'title', case when ta.leave_status = 'approved' then 'Leave Approved' else 'Leave Declined' end,
        'body', 'Your leave for ' || to_char(ta.date, 'DD Mon') || ' was ' || ta.leave_status || '.',
        'channel', 'icdl_class_assignments'
      ) as ev
      from public.teacher_attendance ta
      where ta.teacher_id = p_user_id
        and ta.leave_status in ('approved', 'declined')
        and ta.leave_reviewed_at is not null
        and ta.leave_reviewed_at > v_since
    ) q;
  else
    select coalesce(jsonb_agg(ev), '[]'::jsonb)
    into v_events
    from (
      select jsonb_build_object(
        'event_key', 'adm_daily_' || ta.id::text || '_' || ta.status::text || '_' || ta.leave_status,
        'title', case
          when ta.leave_status = 'pending' then 'Leave Request — ' || coalesce(p.full_name, 'Staff')
          else 'Attendance Marked — ' || coalesce(p.full_name, 'Staff')
        end,
        'body', case
          when ta.leave_status = 'pending' then 'Requested leave (' || coalesce(nullif(trim(ta.leave_reason), ''), 'No reason') || ').'
          else 'Marked Present at campus.'
        end,
        'channel', 'icdl_admin_attendance'
      ) as ev
      from public.teacher_attendance ta
      left join public.profiles p on p.id = ta.teacher_id
      where ta.date = v_today
        and (
          (ta.leave_status = 'pending' and coalesce(ta.created_at, now()) > v_since)
          or (ta.status = 'P' and coalesce(ta.check_in_time, ta.created_at, now()) > v_since)
        )

      union all

      select jsonb_build_object(
        'event_key', 'adm_cls_' || ca.id::text || '_' || ca.status,
        'title', 'Shift Check-In — ' || coalesce(p.full_name, 'Staff'),
        'body', ca.subject_name || ' · ' || ca.scheduled_start || ' - ' || ca.scheduled_end,
        'channel', 'icdl_admin_attendance'
      ) as ev
      from public.class_attendance ca
      left join public.profiles p on p.id = ca.teacher_id
      where ca.date = v_today
        and ca.status in ('P', 'checked_in')
        and coalesce(ca.check_in_time, ca.updated_at) > v_since
    ) q;
  end if;

  return jsonb_build_object(
    'success', true,
    'role', v_role,
    'today', v_today::text,
    'server_ms', (extract(epoch from now()) * 1000)::bigint,
    'on_leave_today', v_on_leave_today,
    'timetable', v_timetable,
    'events', v_events
  );
end;
$$;

create or replace function public.get_due_server_event_push_jobs(p_cron_secret text)
returns table (
  subscription_id uuid,
  provider text,
  endpoint text,
  device_token text,
  p256dh text,
  auth text,
  user_id uuid,
  event_key text,
  title text,
  body text
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_expected text;
  v_local_now timestamp := now() at time zone 'Asia/Kolkata';
  v_today date := v_local_now::date;
  v_cutoff timestamptz := now() - interval '20 minutes';
begin
  select cron_secret into v_expected from public.push_worker_config where id = 1;
  if v_expected is null or coalesce(p_cron_secret, '') = '' or p_cron_secret <> v_expected then
    raise exception 'Unauthorized push worker request.' using errcode = '42501';
  end if;

  return query
  with raw_events as (
    select
      ts.teacher_id as target_uid,
      'shift_new_' || ts.id::text as ev_key,
      'Shift Assigned — ' || ts.subject_name as ev_title,
      ts.start_time || ' - ' || ts.end_time || ' · ' || coalesce(nullif(trim(ts.room), ''), 'Campus') || ' (' || ts.day_of_week || ')' as ev_body
    from public.timetable_schedules ts
    where coalesce(ts.created_at, now()) >= v_cutoff

    union all

    select
      ta.teacher_id as target_uid,
      'leave_' || ta.id::text || '_' || ta.leave_status as ev_key,
      case when ta.leave_status = 'approved' then 'Leave Approved' else 'Leave Declined' end as ev_title,
      'Your leave for ' || to_char(ta.date, 'DD Mon') || ' was ' || ta.leave_status || '.' as ev_body
    from public.teacher_attendance ta
    where ta.leave_status in ('approved', 'declined')
      and ta.leave_reviewed_at is not null
      and ta.leave_reviewed_at >= v_cutoff

    union all

    select
      adm.id as target_uid,
      'adm_cls_' || ca.id::text || '_' || ca.status as ev_key,
      'Shift Check-In — ' || coalesce(p.full_name, 'Staff') as ev_title,
      ca.subject_name || ' · ' || ca.scheduled_start || ' - ' || ca.scheduled_end as ev_body
    from public.class_attendance ca
    left join public.profiles p on p.id = ca.teacher_id
    cross join (
      select id from public.profiles where role::text = 'super_admin' and is_active = true
    ) adm
    where ca.date = v_today
      and ca.status in ('P', 'checked_in')
      and coalesce(ca.check_in_time, ca.updated_at) >= v_cutoff

    union all

    select
      adm.id as target_uid,
      'adm_leave_' || ta.id::text as ev_key,
      'Leave Request — ' || coalesce(p.full_name, 'Staff') as ev_title,
      coalesce(nullif(trim(ta.leave_reason), ''), 'Leave request submitted.') as ev_body
    from public.teacher_attendance ta
    left join public.profiles p on p.id = ta.teacher_id
    cross join (
      select id from public.profiles where role::text = 'super_admin' and is_active = true
    ) adm
    where ta.date = v_today
      and ta.leave_status = 'pending'
      and coalesce(ta.created_at, now()) >= v_cutoff
  )
  select
    ps.id,
    coalesce(ps.provider, 'webpush'),
    ps.endpoint,
    ps.device_token,
    ps.p256dh,
    ps.auth,
    re.target_uid,
    re.ev_key,
    re.ev_title,
    re.ev_body
  from raw_events re
  join public.push_subscriptions ps
    on ps.user_id = re.target_uid
   and ps.enabled = true
  where not exists (
    select 1 from public.push_event_dispatch_log dl
    where dl.user_id = re.target_uid
      and dl.event_key = re.ev_key
  );
end;
$$;
