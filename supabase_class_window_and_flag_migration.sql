-- ============================================================================
-- ICDL PHASE 1: SHIFT WINDOW CUTOFFS, 30M TIMEOUT SWEEPER & FLAG TRACKING
-- ============================================================================
-- Purely additive & idempotent for production databases:
--   - Adds flagging columns (is_flagged, flagged_at, flagged_reason, flag_notified_at)
--     to public.class_attendance.
--   - Silently backfills existing overdue 'checked_in' rows as 'incomplete' with
--     flag_notified_at = now() so the first cron run does not flood Super Admin.
--   - Exposes public.icdl_shift_window_rules() as the single authoritative source
--     for shift timing boundaries in both SQL and Flutter.
--   - Enforces Check-In cutoff: least(start + 15, end - 11), On-Time <= start + 5,
--     and Check-Out deadline: end + 30 minutes (server Asia/Kolkata clock).
--   - Adds sweep_overdue_class_checkouts + unnotified Super Admin alert RPCs using
--     FOR UPDATE SKIP LOCKED and flag_notified_at dedup.
-- ============================================================================

-- 1. ADDITIVE FLAG COLUMNS ON CLASS ATTENDANCE
alter table public.class_attendance
  add column if not exists is_flagged boolean not null default false;
alter table public.class_attendance
  add column if not exists flagged_at timestamptz;
alter table public.class_attendance
  add column if not exists flagged_reason text;
alter table public.class_attendance
  add column if not exists flag_notified_at timestamptz;

create index if not exists idx_class_att_flagged_unnotified
  on public.class_attendance(is_flagged, flag_notified_at)
  where is_flagged = true and flag_notified_at is null;

-- 2. ONE-TIME SILENT BACKFILL FOR LEGACY STALE 'checked_in' ROWS
with legacy_stale as (
  select id
  from public.class_attendance
  where status = 'checked_in'
    and check_out_time is null
    and not is_admin_override
    and (
      date < (now() at time zone 'Asia/Kolkata')::date
      or (
        date = (now() at time zone 'Asia/Kolkata')::date
        and (
          extract(hour from (now() at time zone 'Asia/Kolkata'))::integer * 60
          + extract(minute from (now() at time zone 'Asia/Kolkata'))::integer
        ) > least(1439, scheduled_end_minutes + 30)
      )
    )
)
update public.class_attendance c
set status = 'incomplete',
    is_flagged = true,
    flagged_at = coalesce(c.flagged_at, now()),
    flagged_reason = coalesce(nullif(c.flagged_reason, ''), 'Legacy missed check-out'),
    flag_notified_at = coalesce(c.flag_notified_at, now()),
    verification_method = case
      when coalesce(c.verification_method, 'manual_geofence') = 'manual_geofence'
        then 'auto_flagged_timeout'
      else c.verification_method
    end,
    updated_at = now()
from legacy_stale
where c.id = legacy_stale.id;

-- 3. SINGLE SOURCE OF TRUTH FOR SHIFT TIMING RULES
create or replace function public.icdl_shift_window_rules()
returns jsonb
language sql
immutable
as $$
  select jsonb_build_object(
    'checkin_lead_minutes', 15,
    'checkin_on_time_grace_minutes', 5,
    'checkin_late_cutoff_minutes', 15,
    'checkout_lead_minutes', 10,
    'checkout_grace_minutes', 30
  );
$$;

revoke all on function public.icdl_shift_window_rules() from public;
grant execute on function public.icdl_shift_window_rules() to anon, authenticated, service_role;

-- 4. EXPAND DISPATCH LOG CHECK CONSTRAINT FOR FLAGGED ALERTS
alter table public.push_dispatch_log
  drop constraint if exists push_dispatch_log_reminder_type_check;
alter table public.push_dispatch_log
  add constraint push_dispatch_log_reminder_type_check
  check (reminder_type in ('checkin', 'checkout_open', 'checkout', 'checkout_flagged'));

-- 5. AUTHORITATIVE CHECK-IN / CHECK-OUT RPC WITH STRICT CUTOFFS
create or replace function public.teacher_class_action(
  p_timetable_entry_id uuid,
  p_action text,
  p_campus_id uuid default null,
  p_lat double precision default null,
  p_lng double precision default null,
  p_accuracy_meters double precision default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_action text := upper(trim(coalesce(p_action, '')));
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
begin
  if v_user_id is null then
    return jsonb_build_object('success', false, 'code', 'error', 'message', 'Authentication session expired. Please sign in again.');
  end if;

  if v_action not in ('CHECK_IN', 'CHECK_OUT') then
    return jsonb_build_object('success', false, 'code', 'error', 'message', 'Unsupported class action.');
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
      'distance_meters', v_distance
    );
  end if;

  if v_action = 'CHECK_IN' then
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
      'checked_in', v_arrival_state, now(), p_lat, p_lng,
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
      check_in_time = now(),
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
      'distance_meters', v_distance,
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
      'message', 'Class already completed and marked Present.'
    );
  end if;

  if v_now_mins < v_checkout_open_mins then
    return jsonb_build_object('success', false, 'code', 'outside_window', 'message', 'Check-Out opens 10 minutes before class ends.');
  end if;

  if v_now_mins > v_checkout_close_mins then
    return jsonb_build_object('success', false, 'code', 'window_closed', 'message', 'Class Check-Out deadline (30m after shift end) passed and shift is flagged. Contact Super Admin.');
  end if;

  update public.class_attendance
  set status = 'P',
      check_out_time = now(),
      check_out_lat = p_lat,
      check_out_lng = p_lng,
      check_out_distance_meters = v_distance,
      check_out_accuracy_meters = p_accuracy_meters,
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
    'distance_meters', v_distance,
    'message', 'Checked out! Class marked Present.'
  );
end;
$$;

-- 6. ADMIN OVERRIDE RPC: CLEAR OR SET FLAG METADATA CLEANLY
create or replace function public.admin_override_class_attendance(
  p_timetable_entry_id uuid,
  p_teacher_id uuid,
  p_date date,
  p_new_status text,
  p_reason text
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_admin_id uuid := auth.uid();
  v_clean_status text := trim(coalesce(p_new_status, ''));
  v_clean_reason text := left(trim(coalesce(p_reason, '')), 500);
  v_tt public.timetable_schedules%rowtype;
  v_existing public.class_attendance%rowtype;
  v_campus_id uuid;
  v_start_mins integer;
  v_end_mins integer;
  v_old_audit attendance_status := 'A';
  v_new_audit attendance_status := 'A';
  v_record_id uuid;
begin
  if not public.is_super_admin() then
    return jsonb_build_object('success', false, 'message', 'Unauthorized: Only Super Admin can override class attendance.');
  end if;

  if v_clean_status not in ('P', 'A', 'L', 'incomplete', 'checked_in') then
    return jsonb_build_object('success', false, 'message', 'Invalid class status.');
  end if;

  if v_clean_reason = '' then
    return jsonb_build_object('success', false, 'message', 'Audit reason is required.');
  end if;

  select * into v_tt
  from public.timetable_schedules
  where id = p_timetable_entry_id and teacher_id = p_teacher_id;

  if not found then
    return jsonb_build_object('success', false, 'message', 'Timetable class not found for teacher.');
  end if;

  select id into v_campus_id from public.campuses where is_active = true order by created_at desc limit 1;
  v_start_mins := coalesce(public.icdl_parse_time_minutes(v_tt.start_time), 540);
  v_end_mins := coalesce(public.icdl_parse_time_minutes(v_tt.end_time), 630);

  select * into v_existing
  from public.class_attendance
  where timetable_entry_id = p_timetable_entry_id
    and teacher_id = p_teacher_id
    and date = p_date;

  if found then
    v_old_audit := case v_existing.status when 'P' then 'P'::attendance_status when 'L' then 'L'::attendance_status else 'A'::attendance_status end;
  end if;
  v_new_audit := case v_clean_status when 'P' then 'P'::attendance_status when 'L' then 'L'::attendance_status else 'A'::attendance_status end;

  insert into public.class_attendance (
    timetable_entry_id, teacher_id, campus_id, subject_name, room, date,
    scheduled_start, scheduled_end, scheduled_start_minutes, scheduled_end_minutes,
    status, arrival_status,
    check_in_time, check_out_time,
    leave_status, verification_method,
    is_flagged, flagged_at, flagged_reason, flag_notified_at,
    is_admin_override, overridden_by, overridden_at, remarks, updated_at
  ) values (
    p_timetable_entry_id, p_teacher_id, v_campus_id, v_tt.subject_name, v_tt.room, p_date,
    v_tt.start_time, v_tt.end_time, v_start_mins, v_end_mins,
    v_clean_status, case when v_clean_status = 'P' then 'on_time' else 'none' end,
    case when v_clean_status in ('P', 'checked_in') then now() else null end,
    case when v_clean_status = 'P' then now() else null end,
    case when v_clean_status = 'L' then 'approved' else 'none' end,
    'admin_override',
    v_clean_status = 'incomplete',
    case when v_clean_status = 'incomplete' then now() else null end,
    case when v_clean_status = 'incomplete' then 'Admin flagged: ' || v_clean_reason else null end,
    now(),
    true, v_admin_id, now(), 'Admin Override: ' || v_clean_reason, now()
  )
  on conflict (timetable_entry_id, teacher_id, date) do update set
    status = v_clean_status,
    arrival_status = case when v_clean_status = 'P' then coalesce(nullif(class_attendance.arrival_status, 'none'), 'on_time') else 'none' end,
    check_in_time = case when v_clean_status in ('P', 'checked_in') then coalesce(class_attendance.check_in_time, now()) else null end,
    check_out_time = case when v_clean_status = 'P' then coalesce(class_attendance.check_out_time, now()) else null end,
    leave_status = case when v_clean_status = 'L' then 'approved' else 'none' end,
    verification_method = 'admin_override',
    is_flagged = (v_clean_status = 'incomplete'),
    flagged_at = case when v_clean_status = 'incomplete' then coalesce(class_attendance.flagged_at, now()) else null end,
    flagged_reason = case when v_clean_status = 'incomplete' then coalesce(class_attendance.flagged_reason, 'Admin flagged: ' || v_clean_reason) else null end,
    flag_notified_at = coalesce(class_attendance.flag_notified_at, now()),
    is_admin_override = true,
    overridden_by = v_admin_id,
    overridden_at = now(),
    remarks = 'Admin Override: ' || v_clean_reason,
    updated_at = now()
  returning id into v_record_id;

  insert into public.attendance_audit_logs (
    record_id, record_type, changed_by, old_status, new_status, reason
  ) values (
    p_teacher_id, 'class', v_admin_id, v_old_audit, v_new_audit,
    v_tt.subject_name || ' (' || v_tt.start_time || '): ' || v_clean_reason
  );

  return jsonb_build_object('success', true, 'attendance_id', v_record_id);
end;
$$;

-- 7. SERVER-AUTHORITATIVE 30M OVERDUE CHECK-OUT SWEEPER
create or replace function public.sweep_overdue_class_checkouts(
  p_cron_secret text default null
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_expected text;
  v_swept integer := 0;
  v_local_now timestamp := now() at time zone 'Asia/Kolkata';
  v_today date := v_local_now::date;
  v_now_mins integer := (extract(hour from v_local_now)::integer * 60) + extract(minute from v_local_now)::integer;
begin
  if auth.role() <> 'service_role'
     and session_user not in ('postgres', 'supabase_admin', 'service_role') then
    select cron_secret into v_expected from public.push_worker_config where id = 1;
    if v_expected is null or coalesce(p_cron_secret, '') = '' or p_cron_secret <> v_expected then
      raise exception 'Unauthorized sweeper request.' using errcode = '42501';
    end if;
  end if;

  with due as (
    select c.id
    from public.class_attendance c
    where c.status = 'checked_in'
      and c.check_out_time is null
      and not c.is_admin_override
      and (
        c.date < v_today
        or (
          c.date = v_today
          and v_now_mins > least(1439, c.scheduled_end_minutes + 30)
        )
      )
    for update skip locked
  )
  update public.class_attendance c
  set status = 'incomplete',
      is_flagged = true,
      flagged_at = now(),
      flagged_reason = 'Check-Out missing 30m after shift end',
      verification_method = 'auto_flagged_timeout',
      flag_notified_at = case
        when exists (
          select 1
          from public.push_subscriptions ps
          join public.profiles pr on pr.id = ps.user_id
          where ps.enabled = true
            and (pr.role = 'super_admin' or pr.id = c.teacher_id)
        ) then null
        else now()
      end,
      updated_at = now()
  from due
  where c.id = due.id;

  get diagnostics v_swept = row_count;
  return v_swept;
end;
$$;

-- 8. FETCH UNNOTIFIED FLAGGED CLASS ALERTS FOR SUPER ADMIN & TEACHER
create or replace function public.get_unnotified_flagged_class_jobs(
  p_cron_secret text default null
)
returns table (
  class_attendance_id uuid,
  subscription_id uuid,
  provider text,
  endpoint text,
  device_token text,
  p256dh text,
  auth text,
  recipient_user_id uuid,
  timetable_entry_id uuid,
  rem_date date,
  title text,
  body text
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_expected text;
begin
  if auth.role() <> 'service_role'
     and session_user not in ('postgres', 'supabase_admin', 'service_role') then
    select cron_secret into v_expected from public.push_worker_config where id = 1;
    if v_expected is null or coalesce(p_cron_secret, '') = '' or p_cron_secret <> v_expected then
      raise exception 'Unauthorized flagged alert query.' using errcode = '42501';
    end if;
  end if;

  return query
  with unnotified as (
    select
      ca.id as ca_id,
      ca.teacher_id,
      p.full_name as teacher_name,
      ca.timetable_entry_id as tt_id,
      ca.subject_name,
      ca.scheduled_end,
      ca.date as att_date
    from public.class_attendance ca
    join public.profiles p on p.id = ca.teacher_id
    where ca.is_flagged = true
      and ca.flag_notified_at is null
      and not ca.is_admin_override
  ),
  target_recipients as (
    -- Alert Super Admins (with push subscriptions) about missed checkout flag
    select
      u.ca_id,
      sa.id as recipient_id,
      u.tt_id,
      u.att_date,
      'Flagged Missed Check-Out — ' || u.teacher_name as notif_title,
      u.subject_name || ' (ended ' || u.scheduled_end || ') missed 30m check-out deadline. Review in Class Shifts.' as notif_body
    from unnotified u
    join public.profiles sa
      on sa.role = 'super_admin'
     and sa.is_active = true

    union all

    -- Also notify the teacher once so they know to request admin review
    select
      u.ca_id,
      u.teacher_id as recipient_id,
      u.tt_id,
      u.att_date,
      'Shift Flagged — ' || u.subject_name as notif_title,
      'Check-Out closed 30m after ' || u.scheduled_end || '. Contact Super Admin to review.' as notif_body
    from unnotified u
  )
  select
    tr.ca_id,
    ps.id,
    coalesce(ps.provider, 'webpush'),
    ps.endpoint,
    ps.device_token,
    ps.p256dh,
    ps.auth,
    tr.recipient_id,
    tr.tt_id,
    tr.att_date,
    tr.notif_title,
    tr.notif_body
  from target_recipients tr
  join public.push_subscriptions ps
    on ps.user_id = tr.recipient_id
   and ps.enabled = true;
end;
$$;

create or replace function public.mark_flagged_class_notified(
  p_attendance_ids uuid[],
  p_cron_secret text default null
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_expected text;
  v_updated integer := 0;
begin
  if auth.role() <> 'service_role'
     and session_user not in ('postgres', 'supabase_admin', 'service_role') then
    select cron_secret into v_expected from public.push_worker_config where id = 1;
    if v_expected is null or coalesce(p_cron_secret, '') = '' or p_cron_secret <> v_expected then
      raise exception 'Unauthorized flagged notify ack.' using errcode = '42501';
    end if;
  end if;

  if coalesce(array_length(p_attendance_ids, 1), 0) = 0 then
    return 0;
  end if;

  update public.class_attendance
  set flag_notified_at = coalesce(flag_notified_at, now()),
      updated_at = now()
  where id = any(p_attendance_ids)
    and flag_notified_at is null;

  get diagnostics v_updated = row_count;
  return v_updated;
end;
$$;

-- 9. STRICT RPC GRANTS
revoke all on function public.teacher_class_action(uuid, text, uuid, double precision, double precision, double precision) from public, anon;
grant execute on function public.teacher_class_action(uuid, text, uuid, double precision, double precision, double precision) to authenticated;

revoke all on function public.admin_override_class_attendance(uuid, uuid, date, text, text) from public, anon;
grant execute on function public.admin_override_class_attendance(uuid, uuid, date, text, text) to authenticated;

revoke all on function public.sweep_overdue_class_checkouts(text) from public;
grant execute on function public.sweep_overdue_class_checkouts(text) to anon, authenticated, service_role;

revoke all on function public.get_unnotified_flagged_class_jobs(text) from public;
grant execute on function public.get_unnotified_flagged_class_jobs(text) to anon, authenticated, service_role;

revoke all on function public.mark_flagged_class_notified(uuid[], text) from public;
grant execute on function public.mark_flagged_class_notified(uuid[], text) to anon, authenticated, service_role;
