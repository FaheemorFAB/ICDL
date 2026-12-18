-- ============================================================================
-- ICDL PER-CLASS DAILY SHIFTWISE CHECK-IN & CHECK-OUT MIGRATION (PURELY ADDITIVE)
-- ============================================================================
-- Safe for production databases with live users:
--   - Does NOT drop, truncate, delete, or overwrite any existing rows or tables.
--   - Adds public.class_attendance, timezone-safe RPCs, RLS policies, and
--     Realtime publication cleanly alongside existing tables.
-- ============================================================================

-- 1. PER-CLASS DAILY SHIFTWISE ATTENDANCE TABLE
create table if not exists public.class_attendance (
  id uuid primary key default gen_random_uuid(),
  timetable_entry_id uuid not null references public.timetable_schedules(id) on delete cascade,
  teacher_id uuid not null references public.profiles(id) on delete cascade,
  campus_id uuid references public.campuses(id) on delete set null,
  subject_name text not null,
  room text,
  date date not null default ((now() at time zone 'Asia/Kolkata')::date),
  scheduled_start text not null,
  scheduled_end text not null,
  scheduled_start_minutes integer not null,
  scheduled_end_minutes integer not null,
  status text not null default 'A',
  arrival_status text not null default 'none',
  check_in_time timestamptz,
  check_in_lat double precision,
  check_in_lng double precision,
  check_in_distance_meters double precision,
  check_in_accuracy_meters double precision,
  check_out_time timestamptz,
  check_out_lat double precision,
  check_out_lng double precision,
  check_out_distance_meters double precision,
  check_out_accuracy_meters double precision,
  leave_status text not null default 'none',
  leave_reason text,
  verification_method text not null default 'manual_geofence',
  is_admin_override boolean not null default false,
  overridden_by uuid references public.profiles(id) on delete set null,
  overridden_at timestamptz,
  remarks text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (timetable_entry_id, teacher_id, date)
);

do $$ begin
  alter table public.class_attendance
    add constraint chk_class_att_status
    check (status in ('A', 'checked_in', 'P', 'L', 'incomplete'));
exception when duplicate_object then null;
end $$;

do $$ begin
  alter table public.class_attendance
    add constraint chk_class_att_arrival_status
    check (arrival_status in ('none', 'on_time', 'late'));
exception when duplicate_object then null;
end $$;

do $$ begin
  alter table public.class_attendance
    add constraint chk_class_att_leave_status
    check (leave_status in ('none', 'pending', 'approved', 'declined'));
exception when duplicate_object then null;
end $$;

create index if not exists idx_class_att_teacher_date
  on public.class_attendance(teacher_id, date);
create index if not exists idx_class_att_date
  on public.class_attendance(date);

-- 2. ADMIN OVERRIDE LOCK TRIGGER FOR CLASS ATTENDANCE
create or replace function public.enforce_class_admin_override_lock()
returns trigger as $$
begin
  if (auth.uid() is null and session_user in ('postgres', 'supabase_admin', 'service_role'))
     or auth.role() = 'service_role' then
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  end if;

  if (tg_op = 'UPDATE' or tg_op = 'DELETE') then
    if (old.is_admin_override = true or coalesce(old.remarks, '') ilike 'Admin Override:%')
       and not public.is_super_admin() then
      raise exception 'Class attendance for this date has been locked by Super Admin override.'
        using errcode = '42501';
    end if;
  end if;
  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$ language plpgsql security definer set search_path = public;

drop trigger if exists trg_enforce_class_admin_override_lock on public.class_attendance;
create trigger trg_enforce_class_admin_override_lock
  before update or delete on public.class_attendance
  for each row execute function public.enforce_class_admin_override_lock();

-- 3. SCHEDULE PARSING HELPERS (MATCHING FLUTTER PARSER SEMANTICS)
create or replace function public.icdl_parse_time_minutes(p_raw text)
returns integer
language plpgsql
immutable
as $$
declare
  v_clean text := upper(trim(coalesce(p_raw, '')));
  v_m text[];
  v_hour integer;
  v_min integer;
  v_period text;
begin
  v_m := regexp_match(v_clean, '^(\d{1,2})[:.](\d{2})(?:\s*(AM|PM))?$');
  if v_m is null then
    return null;
  end if;

  v_hour := v_m[1]::integer;
  v_min := v_m[2]::integer;
  v_period := v_m[3];

  if v_min < 0 or v_min > 59 or v_hour < 0 then
    return null;
  end if;

  if v_period is not null then
    if v_hour < 1 or v_hour > 12 then
      return null;
    end if;
    if v_period = 'PM' and v_hour <> 12 then
      v_hour := v_hour + 12;
    elsif v_period = 'AM' and v_hour = 12 then
      v_hour := 0;
    end if;
  elsif v_hour > 23 then
    return null;
  end if;

  return (v_hour * 60) + v_min;
end;
$$;

create or replace function public.icdl_weekday_token(p_tok text)
returns integer
language sql
immutable
as $$
  select case lower(trim(coalesce(p_tok, '')))
    when 'monday' then 1
    when 'mon' then 1
    when 'tuesday' then 2
    when 'tue' then 2
    when 'tues' then 2
    when 'wednesday' then 3
    when 'wed' then 3
    when 'thursday' then 4
    when 'thu' then 4
    when 'thur' then 4
    when 'thurs' then 4
    when 'friday' then 5
    when 'fri' then 5
    when 'saturday' then 6
    when 'sat' then 6
    when 'sunday' then 7
    when 'sun' then 7
    else null
  end;
$$;

create or replace function public.icdl_weekday_matches(p_raw text, p_isodow integer)
returns boolean
language plpgsql
immutable
as $$
declare
  v_lower text := lower(trim(coalesce(p_raw, '')));
  v_parts text[];
  v_start integer;
  v_end integer;
  v_d integer;
  v_i integer;
  v_word text;
begin
  if v_lower = '' or p_isodow < 1 or p_isodow > 7 then
    return false;
  end if;

  if v_lower like '%daily%' or v_lower like '%every day%' or v_lower = 'all' then
    return true;
  end if;

  v_parts := regexp_split_to_array(v_lower, '\s*(?:[-–—]+|\mto\M)\s*');
  if array_length(v_parts, 1) = 2 then
    v_start := public.icdl_weekday_token(v_parts[1]);
    v_end := public.icdl_weekday_token(v_parts[2]);
    if v_start is not null and v_end is not null then
      v_d := v_start;
      for v_i in 1..7 loop
        if v_d = p_isodow then
          return true;
        end if;
        exit when v_d = v_end;
        v_d := (v_d % 7) + 1;
      end loop;
      return false;
    end if;
  end if;

  for v_word in
    select unnest(regexp_split_to_array(v_lower, '[^a-z]+'))
  loop
    if public.icdl_weekday_token(v_word) = p_isodow then
      return true;
    end if;
  end loop;

  return false;
end;
$$;

-- 4. MANUAL PER-CLASS CHECK-IN & CHECK-OUT RPC (MARKS PRESENT ONLY AFTER BOTH SUCCEED)
create or replace function public.teacher_class_action(
  p_timetable_entry_id uuid,
  p_action text,
  p_campus_id uuid,
  p_lat double precision,
  p_lng double precision,
  p_accuracy_meters double precision default null
) returns jsonb
language plpgsql
security definer
set search_path = public, extensions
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

  -- Respect existing daily Admin override or approved Leave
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

    if v_now_mins < greatest(0, v_start_mins - 15) then
      return jsonb_build_object('success', false, 'code', 'outside_window', 'message', 'Check-In opens 15 minutes before class starts.');
    end if;

    if v_now_mins > v_end_mins then
      return jsonb_build_object('success', false, 'code', 'window_closed', 'message', 'Class Check-In window has ended. Contact Super Admin if needed.');
    end if;

    v_arrival_state := case when v_now_mins > (v_start_mins + 15) then 'late' else 'on_time' end;

    insert into public.class_attendance (
      timetable_entry_id, teacher_id, campus_id, subject_name, room, date,
      scheduled_start, scheduled_end, scheduled_start_minutes, scheduled_end_minutes,
      status, arrival_status, check_in_time, check_in_lat, check_in_lng,
      check_in_distance_meters, check_in_accuracy_meters, verification_method, updated_at
    ) values (
      p_timetable_entry_id, v_user_id, v_campus_id, v_tt.subject_name, v_tt.room, v_today,
      v_tt.start_time, v_tt.end_time, v_start_mins, v_end_mins,
      'checked_in', v_arrival_state, now(), p_lat, p_lng,
      v_distance, p_accuracy_meters, 'manual_geofence', now()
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
      updated_at = now()
    returning id into v_record_id;

    return jsonb_build_object(
      'success', true,
      'code', 'checked_in',
      'status', 'checked_in',
      'arrival_status', v_arrival_state,
      'attendance_id', v_record_id,
      'distance_meters', v_distance,
      'message', 'Checked in! Remember to Check Out at class end to mark Present.'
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

  if v_now_mins < greatest(0, v_end_mins - 10) then
    return jsonb_build_object('success', false, 'code', 'outside_window', 'message', 'Check-Out opens 10 minutes before class ends.');
  end if;

  if v_now_mins > least(1439, v_end_mins + 90) then
    return jsonb_build_object('success', false, 'code', 'window_closed', 'message', 'Class Check-Out window closed. Contact Super Admin to resolve.');
  end if;

  update public.class_attendance
  set status = 'P',
      check_out_time = now(),
      check_out_lat = p_lat,
      check_out_lng = p_lng,
      check_out_distance_meters = v_distance,
      check_out_accuracy_meters = p_accuracy_meters,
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

-- 5. SUPER ADMIN CLASS ATTENDANCE OVERRIDE RPC (WITH AUDIT TRAIL)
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
    leave_status, verification_method, is_admin_override, overridden_by, overridden_at, remarks, updated_at
  ) values (
    p_timetable_entry_id, p_teacher_id, v_campus_id, v_tt.subject_name, v_tt.room, p_date,
    v_tt.start_time, v_tt.end_time, v_start_mins, v_end_mins,
    v_clean_status, case when v_clean_status = 'P' then 'on_time' else 'none' end,
    case when v_clean_status in ('P', 'checked_in') then now() else null end,
    case when v_clean_status = 'P' then now() else null end,
    case when v_clean_status = 'L' then 'approved' else 'none' end,
    'admin_override', true, v_admin_id, now(), 'Admin Override: ' || v_clean_reason, now()
  )
  on conflict (timetable_entry_id, teacher_id, date) do update set
    status = v_clean_status,
    arrival_status = case when v_clean_status = 'P' then coalesce(nullif(class_attendance.arrival_status, 'none'), 'on_time') else 'none' end,
    check_in_time = case when v_clean_status in ('P', 'checked_in') then coalesce(class_attendance.check_in_time, now()) else null end,
    check_out_time = case when v_clean_status = 'P' then coalesce(class_attendance.check_out_time, now()) else null end,
    leave_status = case when v_clean_status = 'L' then 'approved' else 'none' end,
    verification_method = 'admin_override',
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

-- 6. GRANTS, RLS & REALTIME
revoke all on function public.teacher_class_action(uuid, text, uuid, double precision, double precision, double precision) from public, anon;
grant execute on function public.teacher_class_action(uuid, text, uuid, double precision, double precision, double precision) to authenticated;

revoke all on function public.admin_override_class_attendance(uuid, uuid, date, text, text) from public, anon;
grant execute on function public.admin_override_class_attendance(uuid, uuid, date, text, text) to authenticated;

alter table public.class_attendance enable row level security;

drop policy if exists "Teachers view own class attendance" on public.class_attendance;
create policy "Teachers view own class attendance"
  on public.class_attendance for select to authenticated
  using (teacher_id = auth.uid() or public.is_super_admin());

drop policy if exists "Super admins manage all class attendance" on public.class_attendance;
create policy "Super admins manage all class attendance"
  on public.class_attendance for all to authenticated
  using (public.is_super_admin())
  with check (public.is_super_admin());

alter table public.class_attendance replica identity full;
do $$ begin
  alter publication supabase_realtime add table public.class_attendance;
exception when duplicate_object then null;
end $$;
