-- ============================================================================
-- ICDL Attendance Portal — Shift-Wise Leave Migration
-- ============================================================================
-- Makes leave requests & approvals strictly per-shift (one leave = one shift),
-- instead of blocking all shifts on the same day.
-- Safe to run multiple times (idempotent).
-- ============================================================================

-- 1. Ensure shift leave audit columns exist on public.class_attendance
alter table public.class_attendance
  add column if not exists leave_status text not null default 'none',
  add column if not exists leave_reason text,
  add column if not exists leave_reviewed_by uuid references public.profiles(id) on delete set null,
  add column if not exists leave_reviewed_at timestamptz;

do $$ begin
  alter table public.class_attendance
    add constraint chk_class_att_status
    check (status in ('A', 'checked_in', 'P', 'L', 'incomplete'));
exception when duplicate_object then null;
end $$;

do $$ begin
  alter table public.class_attendance
    add constraint chk_class_att_leave_status
    check (leave_status in ('none', 'pending', 'approved', 'declined'));
exception when duplicate_object then null;
end $$;

-- 2. Submit a leave request for ONE specific shift (timetable_entry_id + date)
create or replace function public.submit_shift_leave(
  p_timetable_entry_id uuid,
  p_reason text,
  p_date date default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_local_now timestamp := now() at time zone 'Asia/Kolkata';
  v_today date := v_local_now::date;
  v_target_date date := coalesce(p_date, v_today);
  v_isodow integer := extract(isodow from v_target_date)::integer;
  v_clean_reason text := left(trim(coalesce(p_reason, '')), 500);
  v_tt public.timetable_schedules%rowtype;
  v_existing public.class_attendance%rowtype;
  v_campus_id uuid;
  v_start_mins integer;
  v_end_mins integer;
  v_record_id uuid;
begin
  if v_user_id is null then
    raise exception 'Authentication session expired. Please sign in again.';
  end if;

  if not exists (select 1 from public.profiles where id = v_user_id and is_active = true) then
    raise exception 'Account is inactive.';
  end if;

  if v_clean_reason = '' then
    raise exception 'A leave reason is required.';
  end if;

  select * into v_tt
  from public.timetable_schedules
  where id = p_timetable_entry_id and teacher_id = v_user_id;

  if not found then
    raise exception 'Assigned shift not found for your account.';
  end if;

  if not public.icdl_weekday_matches(v_tt.day_of_week, v_isodow) then
    raise exception 'This shift is not scheduled on %.', to_char(v_target_date, 'DD Mon YYYY');
  end if;

  if exists (
    select 1 from public.teacher_attendance
    where teacher_id = v_user_id
      and date = v_target_date
      and is_admin_override = true
  ) then
    raise exception 'Cannot request leave: attendance for this day is locked by Super Admin.';
  end if;

  select * into v_existing
  from public.class_attendance
  where timetable_entry_id = p_timetable_entry_id
    and teacher_id = v_user_id
    and date = v_target_date;

  if found then
    if v_existing.is_admin_override = true then
      raise exception 'Cannot request leave: this shift is locked by Super Admin.';
    end if;
    if v_existing.status in ('P', 'checked_in') then
      raise exception 'Cannot request leave: this shift is already marked Present.';
    end if;
    if v_existing.status = 'L' or v_existing.leave_status = 'approved' then
      raise exception 'Leave is already approved for this shift.';
    end if;
    if v_existing.leave_status = 'pending' then
      raise exception 'A leave request is already pending for this shift.';
    end if;
  end if;

  select id into v_campus_id
  from public.campuses
  where is_active = true
  order by created_at desc
  limit 1;

  v_start_mins := coalesce(public.icdl_parse_time_minutes(v_tt.start_time), 540);
  v_end_mins := coalesce(public.icdl_parse_time_minutes(v_tt.end_time), 630);

  insert into public.class_attendance (
    timetable_entry_id, teacher_id, campus_id, subject_name, room, date,
    scheduled_start, scheduled_end, scheduled_start_minutes, scheduled_end_minutes,
    status, arrival_status,
    leave_status, leave_reason, leave_reviewed_by, leave_reviewed_at,
    verification_method, is_flagged, flagged_at, flagged_reason, updated_at
  ) values (
    p_timetable_entry_id, v_user_id, v_campus_id, v_tt.subject_name, v_tt.room, v_target_date,
    v_tt.start_time, v_tt.end_time, v_start_mins, v_end_mins,
    'A', 'none',
    'pending', v_clean_reason, null, null,
    'shift_leave_request', false, null, null, now()
  )
  on conflict (timetable_entry_id, teacher_id, date) do update set
    campus_id = excluded.campus_id,
    subject_name = excluded.subject_name,
    room = excluded.room,
    scheduled_start = excluded.scheduled_start,
    scheduled_end = excluded.scheduled_end,
    scheduled_start_minutes = excluded.scheduled_start_minutes,
    scheduled_end_minutes = excluded.scheduled_end_minutes,
    status = 'A',
    arrival_status = 'none',
    leave_status = 'pending',
    leave_reason = v_clean_reason,
    leave_reviewed_by = null,
    leave_reviewed_at = null,
    verification_method = 'shift_leave_request',
    is_flagged = false,
    flagged_at = null,
    flagged_reason = null,
    updated_at = now()
  returning id into v_record_id;

  return jsonb_build_object(
    'success', true,
    'attendance_id', v_record_id,
    'timetable_entry_id', p_timetable_entry_id,
    'date', v_target_date::text,
    'leave_status', 'pending',
    'message', 'Shift leave request submitted.'
  );
end;
$$;

revoke all on function public.submit_shift_leave(uuid, text, date) from public, anon;
grant execute on function public.submit_shift_leave(uuid, text, date) to authenticated;

-- 3. Super Admin review (Approve / Decline) for ONE specific shift leave
create or replace function public.review_shift_leave(
  p_class_attendance_id uuid,
  p_approve boolean,
  p_review_note text default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_admin_id uuid := auth.uid();
  v_ca public.class_attendance%rowtype;
  v_clean_note text := left(trim(coalesce(p_review_note, '')), 300);
  v_old_audit attendance_status := 'A';
  v_new_audit attendance_status := case when p_approve then 'L'::attendance_status else 'A'::attendance_status end;
  v_isodow integer;
  v_shifts_total integer := 0;
  v_shifts_leave integer := 0;
  v_shifts_present integer := 0;
  v_campus_id uuid;
begin
  if not public.is_super_admin() then
    return jsonb_build_object('success', false, 'message', 'Only Super Admin can review shift leave requests.');
  end if;

  select * into v_ca
  from public.class_attendance
  where id = p_class_attendance_id;

  if not found then
    return jsonb_build_object('success', false, 'message', 'Shift leave request not found.');
  end if;

  v_old_audit := case v_ca.status when 'P' then 'P'::attendance_status when 'L' then 'L'::attendance_status else 'A'::attendance_status end;

  update public.class_attendance
  set
    status = case when p_approve then 'L' else 'A' end,
    arrival_status = 'none',
    check_in_time = null,
    check_out_time = null,
    leave_status = case when p_approve then 'approved' else 'declined' end,
    leave_reviewed_by = v_admin_id,
    leave_reviewed_at = now(),
    is_flagged = false,
    flagged_at = null,
    flagged_reason = null,
    remarks = case
      when v_clean_note <> '' then v_clean_note
      when p_approve then 'Approved shift leave'
      else 'Shift leave declined'
    end,
    updated_at = now()
  where id = p_class_attendance_id;

  -- Check if ALL scheduled shifts on v_ca.date are now approved Leave;
  -- only then reflect Leave 'L' on daily teacher_attendance (without ever clobbering Present shifts).
  v_isodow := extract(isodow from v_ca.date)::integer;
  select count(distinct key_id)::integer
  into v_shifts_total
  from (
    select ts.id::text as key_id
    from public.timetable_schedules ts
    where ts.teacher_id = v_ca.teacher_id
      and public.icdl_weekday_matches(ts.day_of_week, v_isodow)
    union
    select coalesce(ca.timetable_entry_id::text, ca.id::text) as key_id
    from public.class_attendance ca
    where ca.teacher_id = v_ca.teacher_id
      and ca.date = v_ca.date
  ) all_keys;

  select
    count(distinct coalesce(ca.timetable_entry_id::text, ca.id::text)) filter (where ca.status in ('P', 'checked_in') and coalesce(ca.is_flagged, false) = false)::integer,
    count(distinct coalesce(ca.timetable_entry_id::text, ca.id::text)) filter (where ca.status = 'L' or ca.leave_status = 'approved')::integer
  into v_shifts_present, v_shifts_leave
  from public.class_attendance ca
  where ca.teacher_id = v_ca.teacher_id
    and ca.date = v_ca.date;

  if p_approve and v_shifts_present = 0 and v_shifts_total > 0 and v_shifts_leave >= v_shifts_total then
    select coalesce(v_ca.campus_id, (select id from public.campuses where is_active = true order by created_at desc limit 1))
    into v_campus_id;

    insert into public.teacher_attendance (
      teacher_id, campus_id, date, status, leave_status, leave_reason,
      leave_reviewed_by, leave_reviewed_at, verified_by_geofence, remarks
    ) values (
      v_ca.teacher_id, v_campus_id, v_ca.date, 'L', 'approved', v_ca.leave_reason,
      v_admin_id, now(), false, 'All shifts on approved leave'
    )
    on conflict (teacher_id, date) do update set
      status = 'L',
      leave_status = 'approved',
      leave_reason = coalesce(excluded.leave_reason, teacher_attendance.leave_reason),
      leave_reviewed_by = v_admin_id,
      leave_reviewed_at = now(),
      remarks = 'All shifts on approved leave'
    where coalesce(teacher_attendance.is_admin_override, false) = false;
  end if;

  insert into public.attendance_audit_logs (
    record_id, record_type, changed_by, old_status, new_status, reason
  ) values (
    v_ca.teacher_id, 'class', v_admin_id, v_old_audit, v_new_audit,
    v_ca.subject_name || ' (' || v_ca.scheduled_start || '–' || v_ca.scheduled_end || '): '
      || case when p_approve then 'Approved shift leave' else 'Declined shift leave' end
      || case when v_clean_note <> '' then ' (' || v_clean_note || ')' else '' end
  );

  return jsonb_build_object(
    'success', true,
    'attendance_id', p_class_attendance_id,
    'leave_status', case when p_approve then 'approved' else 'declined' end
  );
end;
$$;

revoke all on function public.review_shift_leave(uuid, boolean, text) from public, anon;
grant execute on function public.review_shift_leave(uuid, boolean, text) to authenticated;

-- 4. Update teacher_class_action so leave only blocks THAT specific shift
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

  if found and (
    v_existing.is_admin_override = true
    or v_existing.status = 'L'
    or v_existing.leave_status in ('pending', 'approved')
  ) then
    return jsonb_build_object(
      'success', false,
      'locked', true,
      'code', 'locked',
      'message', case
        when v_existing.leave_status = 'pending' then 'A leave request is pending for this shift.'
        when v_existing.status = 'L' or v_existing.leave_status = 'approved' then 'This shift is on approved leave.'
        else 'Shift attendance is locked by Super Admin override.'
      end
    );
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
    leave_status, leave_reason,
    is_flagged, flagged_at, flagged_reason, flag_notified_at, updated_at
  ) values (
    p_timetable_entry_id, v_user_id, v_campus_id, v_tt.subject_name, v_tt.room, v_today,
    v_tt.start_time, v_tt.end_time, v_start_mins, v_end_mins,
    'P', v_arrival_state, now(), p_lat, p_lng,
    v_distance, p_accuracy_meters, 'manual_geofence',
    'none', null,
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
    leave_status = case when class_attendance.leave_status = 'declined' then 'declined' else 'none' end,
    is_flagged = false,
    flagged_at = null,
    flagged_reason = null,
    flag_notified_at = null,
    updated_at = now()
  returning id into v_record_id;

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

-- 5. Update sync_device_background_events to pass per-shift leave flags & shift leave notifications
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
  v_leave_entry_ids jsonb := '[]'::jsonb;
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

    select coalesce(jsonb_agg(distinct ca.timetable_entry_id::text), '[]'::jsonb)
    into v_leave_entry_ids
    from public.class_attendance ca
    where ca.teacher_id = p_user_id
      and ca.date = v_today
      and (ca.status = 'L' or ca.leave_status in ('pending', 'approved'));

    select coalesce(jsonb_agg(jsonb_build_object(
      'id', ts.id,
      'subject', ts.subject_name,
      'startTime', ts.start_time,
      'endTime', ts.end_time,
      'room', coalesce(nullif(trim(ts.room), ''), 'Campus'),
      'dayOfWeek', ts.day_of_week,
      'checkedIn', coalesce(ca.status in ('P', 'checked_in'), false),
      'checkedOut', coalesce(ca.status in ('P', 'checked_in'), false),
      'onLeave', coalesce(ca.status = 'L' or ca.leave_status in ('pending', 'approved'), false)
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

      union all

      select jsonb_build_object(
        'event_key', 'shift_leave_' || ca.id::text || '_' || ca.leave_status,
        'title', case when ca.leave_status = 'approved' then 'Shift Leave Approved — ' || ca.subject_name else 'Shift Leave Declined — ' || ca.subject_name end,
        'body', ca.scheduled_start || ' - ' || ca.scheduled_end || ' on ' || to_char(ca.date, 'DD Mon') || ' was ' || ca.leave_status || '.',
        'channel', 'icdl_class_assignments'
      ) as ev
      from public.class_attendance ca
      where ca.teacher_id = p_user_id
        and ca.leave_status in ('approved', 'declined')
        and ca.leave_reviewed_at is not null
        and ca.leave_reviewed_at > v_since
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

      union all

      select jsonb_build_object(
        'event_key', 'adm_shift_leave_' || ca.id::text || '_' || ca.leave_status,
        'title', 'Shift Leave Request — ' || coalesce(p.full_name, 'Staff'),
        'body', ca.subject_name || ' (' || ca.scheduled_start || ' - ' || ca.scheduled_end || ') · ' || coalesce(nullif(trim(ca.leave_reason), ''), 'No reason'),
        'channel', 'icdl_admin_attendance'
      ) as ev
      from public.class_attendance ca
      left join public.profiles p on p.id = ca.teacher_id
      where ca.date = v_today
        and ca.leave_status = 'pending'
        and coalesce(ca.updated_at, ca.created_at, now()) > v_since
    ) q;
  end if;

  return jsonb_build_object(
    'success', true,
    'role', v_role,
    'today', v_today::text,
    'server_ms', (extract(epoch from now()) * 1000)::bigint,
    'on_leave_today', v_on_leave_today,
    'leave_entry_ids', v_leave_entry_ids,
    'timetable', v_timetable,
    'events', v_events
  );
end;
$$;

-- 6. Update get_due_server_event_push_jobs with shift leave review + request notifications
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
      ca.teacher_id as target_uid,
      'shift_leave_' || ca.id::text || '_' || ca.leave_status as ev_key,
      case when ca.leave_status = 'approved' then 'Shift Leave Approved — ' || ca.subject_name else 'Shift Leave Declined — ' || ca.subject_name end as ev_title,
      ca.scheduled_start || ' - ' || ca.scheduled_end || ' on ' || to_char(ca.date, 'DD Mon') || ' was ' || ca.leave_status || '.' as ev_body
    from public.class_attendance ca
    where ca.leave_status in ('approved', 'declined')
      and ca.leave_reviewed_at is not null
      and ca.leave_reviewed_at >= v_cutoff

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

    union all

    select
      adm.id as target_uid,
      'adm_shift_leave_' || ca.id::text || '_' || ca.leave_status as ev_key,
      'Shift Leave Request — ' || coalesce(p.full_name, 'Staff') as ev_title,
      ca.subject_name || ' (' || ca.scheduled_start || ' - ' || ca.scheduled_end || ') · ' || coalesce(nullif(trim(ca.leave_reason), ''), 'No reason') as ev_body
    from public.class_attendance ca
    left join public.profiles p on p.id = ca.teacher_id
    cross join (
      select id from public.profiles where role::text = 'super_admin' and is_active = true
    ) adm
    where ca.date = v_today
      and ca.leave_status = 'pending'
      and coalesce(ca.updated_at, ca.created_at, now()) >= v_cutoff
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

-- 7. Update get_due_class_push_jobs so check-in-only reminders work for teachers + managers
--    and only suppress shifts whose individual class_attendance is on leave.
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
  with active_staff as (
    select p.id as teacher_id
    from public.profiles p
    where p.role::text in ('teacher', 'manager')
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
    join active_staff stf on stf.teacher_id = ts.teacher_id
    where public.icdl_weekday_matches(ts.day_of_week, v_isodow)
  ),
  due_jobs as (
    select
      s.teacher_id,
      s.entry_id,
      v_today as rem_date,
      'checkin'::text as rem_type,
      s.subject_name,
      s.clean_room as room,
      s.start_time,
      s.end_time,
      'Shift Starting in 15m — ' || s.subject_name as notif_title,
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
  )
  select
    ps.id as subscription_id,
    coalesce(ps.provider, 'webpush') as provider,
    ps.endpoint,
    ps.device_token,
    ps.p256dh,
    ps.auth,
    j.teacher_id as user_id,
    j.entry_id as timetable_entry_id,
    j.rem_date as reminder_date,
    j.rem_type as reminder_type,
    j.subject_name,
    j.room,
    j.start_time,
    j.end_time,
    j.notif_title as title,
    j.notif_body as body
  from due_jobs j
  join public.push_subscriptions ps
    on ps.user_id = j.teacher_id
   and ps.enabled = true;
end;
$$;

revoke all on function public.get_due_class_push_jobs(text) from public;
grant execute on function public.get_due_class_push_jobs(text) to anon, authenticated;
