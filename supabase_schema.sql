-- ============================================================================
-- ICDL FACULTY & TEACHER ATTENDANCE SYSTEM - PRODUCTION DATABASE SCHEMA
-- ============================================================================
-- 1. Dual Authentication:
--    - Super Admin: Issued ID (ADMIN-001) / Email (admin@icdl.org) + Strong Password
--    - Teachers: Issued ID (e.g. T-1001) / Email + Password via Supabase Auth
-- 2. Dynamic Subject & Module Allocation managed by Super Admin
-- 3. 10-meter High-Precision Geofenced Campus Validation (Haversine)
-- 4. Dedicated Teacher Leave Submission with Mandatory Reason Text
-- 5. Row Level Security (RLS) & Immutable Audit Logging
-- ============================================================================

-- Enable pgcrypto for UUID generation and bcrypt password hashing
create extension if not exists "pgcrypto";

-- ----------------------------------------------------------------------------
-- 1. ENUMS
-- ----------------------------------------------------------------------------
do $$ begin
  create type user_role as enum ('super_admin', 'teacher');
exception when duplicate_object then null;
end $$;

do $$ begin
  create type attendance_status as enum ('P', 'A', 'L');
exception when duplicate_object then null;
end $$;

-- ----------------------------------------------------------------------------
-- 2. CAMPUSES (GEOFENCE ZONES - DEFAULT 10 METERS)
-- ----------------------------------------------------------------------------
create table if not exists campuses (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  address text,
  latitude double precision not null,
  longitude double precision not null,
  radius_meters double precision not null default 10.0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- ----------------------------------------------------------------------------
-- 3. SUBJECTS & MODULES (MANAGED BY SUPER ADMIN)
-- ----------------------------------------------------------------------------
create table if not exists subjects (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  code text,
  department text,
  description text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- ----------------------------------------------------------------------------
-- 4. PROFILES (FACULTY & ADMIN DIRECTORY)
-- ----------------------------------------------------------------------------
create table if not exists profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  issued_id text unique, -- e.g. ADMIN-001 for admin, T-1001 for teachers
  email text,
  full_name text not null,
  role user_role not null default 'teacher',
  campus_id uuid references campuses(id),
  assigned_classes text[] default '{}', -- Assigned subjects/modules
  department text,
  avatar_url text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table profiles add column if not exists assigned_classes text[] default '{}';
alter table profiles add column if not exists avatar_url text;

create index if not exists idx_profiles_issued_id on profiles(issued_id);
create index if not exists idx_profiles_role on profiles(role);
create index if not exists idx_profiles_email on profiles(email);

-- ----------------------------------------------------------------------------
-- 5. NEW USER AUTO-PROVISIONING TRIGGER
-- ----------------------------------------------------------------------------
create or replace function public.handle_new_auth_user()
returns trigger as $$
declare
  v_default_campus uuid := '11111111-1111-1111-1111-111111111111';
  v_role user_role := 'teacher';
  v_name text;
  v_avatar text;
  v_dept text;
begin
  if lower(new.email) = 'admin@icdl.org' or lower(new.email) = 'superadmin@icdl.org' then
    v_role := 'super_admin';
  end if;

  v_name := coalesce(
    new.raw_user_meta_data->>'full_name',
    new.raw_user_meta_data->>'name',
    split_part(new.email, '@', 1)
  );

  v_dept := new.raw_user_meta_data->>'department';
  v_avatar := new.raw_user_meta_data->>'avatar_url';

  insert into public.profiles (
    id,
    issued_id,
    email,
    full_name,
    role,
    campus_id,
    department,
    avatar_url,
    is_active
  ) values (
    new.id,
    case
      when v_role = 'super_admin' then 'ADMIN-001'
      else nullif(upper(trim(coalesce(new.raw_user_meta_data->>'issued_id', ''))), '')
    end,
    lower(trim(new.email)),
    v_name,
    v_role,
    v_default_campus,
    v_dept,
    v_avatar,
    true
  ) on conflict (id) do update set
    email = lower(trim(excluded.email)),
    issued_id = coalesce(nullif(upper(trim(profiles.issued_id)), ''), excluded.issued_id),
    full_name = coalesce(nullif(trim(profiles.full_name), ''), excluded.full_name),
    department = coalesce(nullif(trim(profiles.department), ''), excluded.department),
    avatar_url = coalesce(excluded.avatar_url, profiles.avatar_url),
    is_active = coalesce(profiles.is_active, true),
    updated_at = now();

  return new;
end;
$$ language plpgsql security definer set search_path = public, auth;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_auth_user();

-- ----------------------------------------------------------------------------
-- 6. TEACHER ATTENDANCE (10M GEOFENCED CHECK-IN OR LEAVE NOTICE)
-- ----------------------------------------------------------------------------
create table if not exists teacher_attendance (
  id uuid primary key default gen_random_uuid(),
  teacher_id uuid not null references profiles(id) on delete cascade,
  campus_id uuid not null references campuses(id) on delete cascade,
  date date not null default current_date,
  check_in_time timestamptz not null default now(),
  status attendance_status not null default 'P',
  leave_reason text,
  device_lat double precision,
  device_lng double precision,
  distance_meters double precision,
  verified_by_geofence boolean not null default false,
  remarks text,
  created_at timestamptz not null default now(),
  unique (teacher_id, date)
);

alter table teacher_attendance add column if not exists leave_reason text;
alter table teacher_attendance add column if not exists leave_status text not null default 'none';
alter table teacher_attendance add column if not exists leave_reviewed_by uuid references public.profiles(id) on delete set null;
alter table teacher_attendance add column if not exists leave_reviewed_at timestamptz;
alter table teacher_attendance add column if not exists is_admin_override boolean not null default false;
alter table teacher_attendance add column if not exists overridden_by uuid references public.profiles(id) on delete set null;
alter table teacher_attendance add column if not exists overridden_at timestamptz;

do $$ begin
  alter table public.teacher_attendance
    add constraint chk_teacher_att_leave_status
    check (leave_status in ('none', 'pending', 'approved', 'declined'));
exception when duplicate_object then null;
end $$;

-- Enforce Admin Override Lock at the database layer:
-- Once Super Admin overrides a teacher's date, only a Super Admin (or SQL Editor / service_role migration) can modify or delete it.
create or replace function public.enforce_admin_override_lock()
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
      raise exception 'Attendance for this date has been locked by Super Admin override.'
        using errcode = '42501';
    end if;
  end if;
  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$ language plpgsql security definer set search_path = public;

drop trigger if exists trg_enforce_admin_override_lock on public.teacher_attendance;
create trigger trg_enforce_admin_override_lock
  before update or delete on public.teacher_attendance
  for each row execute function public.enforce_admin_override_lock();

update public.teacher_attendance
set leave_status = 'approved'
where status = 'L'
  and coalesce(leave_status, 'none') = 'none';

update public.teacher_attendance
set is_admin_override = true
where coalesce(remarks, '') ilike 'Admin Override:%'
  and is_admin_override = false;

create index if not exists idx_teacher_att_date on teacher_attendance(date);
create index if not exists idx_teacher_att_teacher on teacher_attendance(teacher_id);

-- ----------------------------------------------------------------------------
-- 7. AUDIT LOG (ADMINISTRATIVE OVERRIDES)
-- ----------------------------------------------------------------------------
create table if not exists attendance_audit_logs (
  id uuid primary key default gen_random_uuid(),
  record_id uuid not null,
  record_type text not null default 'teacher',
  changed_by uuid not null references profiles(id),
  old_status attendance_status not null,
  new_status attendance_status not null,
  reason text not null,
  created_at timestamptz not null default now()
);

-- ----------------------------------------------------------------------------
-- 8. STORED PROCEDURES (HAVERSINE DISTANCE, CHECKIN & ADMIN OPS)
-- ----------------------------------------------------------------------------

-- Check if coordinates are within campus geofence (default 100m, configurable)
create or replace function check_campus_proximity(
  p_campus_id uuid,
  p_lat double precision,
  p_lng double precision
) returns table(is_inside boolean, distance_meters double precision, radius_meters double precision) as $$
declare
  v_camp_lat double precision;
  v_camp_lng double precision;
  v_radius double precision;
  v_dist double precision;
begin
  select latitude, longitude, coalesce(c.radius_meters, 100.0)
  into v_camp_lat, v_camp_lng, v_radius
  from campuses c
  where id = p_campus_id and is_active = true;

  if not found then
    raise exception 'Campus not found or inactive';
  end if;

  v_dist := 6371000 * acos(
    least(1.0, greatest(-1.0,
      cos(radians(v_camp_lat)) * cos(radians(p_lat)) *
      cos(radians(p_lng) - radians(v_camp_lng)) +
      sin(radians(v_camp_lat)) * sin(radians(p_lat))
    ))
  );

  return query select (v_dist <= v_radius), v_dist, v_radius;
end;
$$ language plpgsql security definer set search_path = public, extensions;

-- Teacher Self Check-In within configured campus geofence
create or replace function teacher_self_checkin(
  p_campus_id uuid,
  p_lat double precision,
  p_lng double precision
) returns jsonb as $$
declare
  v_user_id uuid := auth.uid();
  v_inside boolean;
  v_distance double precision;
  v_radius double precision;
  v_record_id uuid;
begin
  if v_user_id is null then
    return jsonb_build_object(
      'success', false,
      'message', 'Authentication session expired. Please sign in again.'
    );
  end if;

  if not exists (
    select 1 from public.profiles where id = v_user_id and is_active = true
  ) then
    return jsonb_build_object(
      'success', false,
      'message', 'Faculty account is inactive.'
    );
  end if;

  if p_lat is null or p_lng is null or p_lat < -90 or p_lat > 90 or p_lng < -180 or p_lng > 180 then
    return jsonb_build_object(
      'success', false,
      'message', 'Invalid GPS coordinates.'
    );
  end if;

  if exists (
    select 1 from public.teacher_attendance
    where teacher_id = v_user_id
      and date = current_date
      and (is_admin_override = true or coalesce(remarks, '') ilike 'Admin Override:%')
  ) then
    return jsonb_build_object(
      'success', false,
      'locked', true,
      'message', 'Attendance for today is locked by Super Admin override.'
    );
  end if;

  select is_inside, distance_meters, radius_meters
  into v_inside, v_distance, v_radius
  from public.check_campus_proximity(p_campus_id, p_lat, p_lng);

  if not v_inside then
    return jsonb_build_object(
      'success', false,
      'message', 'Outside campus boundary. Ensure Precise Location is active and retry.',
      'distance_meters', v_distance
    );
  end if;

  insert into public.teacher_attendance (
    teacher_id, campus_id, date, check_in_time, status,
    device_lat, device_lng, distance_meters, verified_by_geofence, leave_reason, leave_status, is_admin_override
  ) values (
    v_user_id, p_campus_id, current_date, now(), 'P',
    p_lat, p_lng, v_distance, true, null, 'none', false
  )
  on conflict (teacher_id, date) do update set
    check_in_time = now(),
    status = 'P',
    device_lat = p_lat,
    device_lng = p_lng,
    distance_meters = v_distance,
    verified_by_geofence = true,
    leave_reason = null,
    leave_status = 'none'
  returning id into v_record_id;

  return jsonb_build_object(
    'success', true,
    'message', 'Checked in! Marked Present for today.',
    'attendance_id', v_record_id,
    'distance_meters', v_distance
  );
end;
$$ language plpgsql security definer set search_path = public, extensions;

-- Teacher Leave Request (Remains Absent 'A' with leave_status = 'pending' until Super Admin approves)
create or replace function public.submit_teacher_leave(
  p_reason text,
  p_date date default current_date
) returns jsonb as $$
declare
  v_user_id uuid := auth.uid();
  v_clean_reason text := left(trim(coalesce(p_reason, '')), 500);
  v_target_date date := coalesce(p_date, current_date);
  v_campus_id uuid;
  v_record_id uuid;
begin
  if v_user_id is null then
    return jsonb_build_object('success', false, 'message', 'Authentication session expired. Please sign in again.');
  end if;

  if v_clean_reason = '' then
    return jsonb_build_object('success', false, 'message', 'Please provide a leave reason.');
  end if;

  if not exists (
    select 1 from public.profiles where id = v_user_id and is_active = true
  ) then
    return jsonb_build_object('success', false, 'message', 'Faculty account is inactive.');
  end if;

  if exists (
    select 1 from public.teacher_attendance
    where teacher_id = v_user_id
      and date = v_target_date
      and (is_admin_override = true or coalesce(remarks, '') ilike 'Admin Override:%')
  ) then
    return jsonb_build_object('success', false, 'locked', true, 'message', 'Locked by Super Admin override. Contact administration to update.');
  end if;

  select id into v_campus_id from public.campuses where is_active = true order by created_at desc limit 1;
  if v_campus_id is null then
    v_campus_id := '11111111-1111-1111-1111-111111111111';
  end if;

  insert into public.teacher_attendance (
    teacher_id, campus_id, date, check_in_time, status,
    leave_status, leave_reason, remarks, verified_by_geofence, is_admin_override
  ) values (
    v_user_id, v_campus_id, v_target_date, now(), 'A',
    'pending', v_clean_reason, 'Leave Pending Approval: ' || v_clean_reason, false, false
  )
  on conflict (teacher_id, date) do update set
    check_in_time = now(),
    status = 'A',
    leave_status = 'pending',
    leave_reason = v_clean_reason,
    remarks = 'Leave Pending Approval: ' || v_clean_reason,
    verified_by_geofence = false
  returning id into v_record_id;

  return jsonb_build_object('success', true, 'attendance_id', v_record_id);
end;
$$ language plpgsql security definer set search_path = public, extensions;

-- Resolves login identifier (ADMIN-001, T-1001, or email) to auth email
create or replace function resolve_identifier_login(p_identifier text)
returns text as $$
declare
  v_raw text := trim(coalesce(p_identifier, ''));
  v_clean text := upper(v_raw);
  v_email text;
begin
  if v_raw = '' or length(v_raw) > 120 or v_raw !~ '^[A-Za-z0-9._@+\-]+$' then
    return null;
  end if;

  if position('@' in v_raw) > 0 then
    return lower(v_raw);
  end if;

  select lower(trim(coalesce(nullif(p.email, ''), u.email))) into v_email
  from public.profiles p
  left join auth.users u on u.id = p.id
  where upper(trim(coalesce(p.issued_id, u.raw_user_meta_data->>'issued_id', ''))) = v_clean
    and coalesce(p.is_active, true) = true
  limit 1;

  if v_email is not null then
    return v_email;
  end if;

  if v_clean = 'ADMIN-001' or v_clean = 'SUPERADMIN' or v_clean = 'ADMIN' then
    return 'admin@icdl.org';
  end if;

  if v_clean = 'T-1001' or v_clean = 'TEACHER-001' or v_clean = 'TEACHER' then
    return 'teacher@icdl.org';
  end if;

  return lower(v_raw) || '@icdl.org';
end;
$$ language plpgsql security definer set search_path = public, auth, extensions;

-- Super Admin: Register a new Teacher directly with custom credentials & subjects
create or replace function admin_create_teacher(
  p_email text,
  p_password text,
  p_full_name text,
  p_issued_id text,
  p_department text,
  p_assigned_classes text[]
) returns jsonb as $$
declare
  v_admin_role user_role;
  v_user_id uuid := gen_random_uuid();
  v_clean_email text := lower(trim(p_email));
  v_clean_issued_id text := nullif(upper(trim(coalesce(p_issued_id, ''))), '');
  v_hashed_pw text;
  v_default_campus uuid := '11111111-1111-1111-1111-111111111111';
  v_existing_id uuid;
  v_id_owner uuid;
begin
  select role into v_admin_role from public.profiles where id = auth.uid();
  if v_admin_role is distinct from 'super_admin' then
    return jsonb_build_object('success', false, 'message', 'Unauthorized: Only Super Admin can register faculty');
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
        'message', 'Teacher ID ' || v_clean_issued_id || ' already belongs to another account.'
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

    -- Ensure valid email identity exists for GoTrue signInWithPassword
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
      'teacher',
      v_default_campus,
      nullif(trim(p_department), ''),
      coalesce(p_assigned_classes, '{}'),
      true
    ) on conflict (id) do update set
      email = v_clean_email,
      full_name = coalesce(nullif(trim(p_full_name), ''), profiles.full_name),
      issued_id = coalesce(nullif(upper(trim(p_issued_id)), ''), profiles.issued_id),
      department = coalesce(nullif(trim(p_department), ''), profiles.department),
      assigned_classes = case
        when p_assigned_classes is not null and cardinality(p_assigned_classes) > 0 then p_assigned_classes
        else profiles.assigned_classes
      end,
      is_active = true,
      updated_at = now();

    return jsonb_build_object('success', true, 'message', 'Teacher updated successfully', 'user_id', v_existing_id);
  end if;

  insert into auth.users (
    id, instance_id, aud, role, email, encrypted_password,
    email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    confirmation_token, email_change, email_change_token_new, recovery_token
  ) values (
    v_user_id, '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', v_clean_email, v_hashed_pw,
    now(), '{"provider": "email", "providers": ["email"]}'::jsonb,
    jsonb_build_object('full_name', trim(p_full_name), 'role', 'teacher', 'issued_id', nullif(upper(trim(p_issued_id)), '')),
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
    'teacher', v_default_campus, trim(p_department), coalesce(p_assigned_classes, '{}'), true
  ) on conflict (id) do update set
    email = excluded.email,
    issued_id = coalesce(excluded.issued_id, profiles.issued_id),
    full_name = excluded.full_name,
    department = excluded.department,
    assigned_classes = excluded.assigned_classes,
    is_active = true,
    updated_at = now();

  return jsonb_build_object('success', true, 'message', 'Teacher created successfully', 'user_id', v_user_id);
end;
$$ language plpgsql security definer set search_path = public, auth, extensions;

-- Super Admin: Delete a teacher cleanly from auth.users (cascading to profiles & attendance)
create or replace function public.admin_delete_teacher(p_teacher_id uuid)
returns jsonb as $$
declare
  v_admin_role user_role;
begin
  select role into v_admin_role from public.profiles where id = auth.uid();
  if v_admin_role is distinct from 'super_admin' then
    return jsonb_build_object('success', false, 'message', 'Unauthorized: Only Super Admin can delete faculty');
  end if;
  if p_teacher_id = auth.uid() then
    return jsonb_build_object('success', false, 'message', 'Cannot delete active Super Admin account.');
  end if;

  delete from auth.users where id = p_teacher_id;
  delete from public.profiles where id = p_teacher_id;
  return jsonb_build_object('success', true, 'message', 'Faculty deleted successfully');
end;
$$ language plpgsql security definer set search_path = public, auth;

-- ----------------------------------------------------------------------------
-- 9. ROW LEVEL SECURITY (RLS) POLICIES (NON-RECURSIVE SECURITY DEFINER)
-- ----------------------------------------------------------------------------
create or replace function public.is_super_admin()
returns boolean as $$
begin
  return exists (
    select 1
    from public.profiles
    where id = auth.uid() and role = 'super_admin'
  );
end;
$$ language plpgsql security definer set search_path = public;

create or replace function public.get_my_role()
returns user_role
language sql
security definer
stable
set search_path = public
as $$
  select role from profiles where id = auth.uid() limit 1;
$$;

revoke all on function public.is_super_admin() from public, anon;
revoke all on function public.get_my_role() from public, anon;
grant execute on function public.is_super_admin() to authenticated;
grant execute on function public.get_my_role() to authenticated;

revoke all on function public.teacher_self_checkin(uuid, double precision, double precision) from public, anon;
grant execute on function public.teacher_self_checkin(uuid, double precision, double precision) to authenticated;

revoke all on function public.submit_teacher_leave(text, date) from public, anon;
grant execute on function public.submit_teacher_leave(text, date) to authenticated;

revoke all on function public.admin_create_teacher(text, text, text, text, text, text[]) from public, anon;
grant execute on function public.admin_create_teacher(text, text, text, text, text, text[]) to authenticated;

revoke all on function public.admin_delete_teacher(uuid) from public, anon;
grant execute on function public.admin_delete_teacher(uuid) to authenticated;

revoke all on function public.resolve_identifier_login(text) from public;
grant execute on function public.resolve_identifier_login(text) to anon, authenticated;

-- Guard sensitive profile columns (prevents non-admin privilege escalation on role/issued_id/is_active)
create or replace function public.guard_profile_sensitive_columns()
returns trigger as $$
begin
  if (auth.uid() is null and session_user in ('postgres', 'supabase_admin', 'service_role'))
     or auth.role() = 'service_role' then
    return new;
  end if;
  if not public.is_super_admin() then
    new.role := old.role;
    new.issued_id := old.issued_id;
    new.campus_id := old.campus_id;
    new.is_active := old.is_active;
  end if;
  return new;
end;
$$ language plpgsql security definer set search_path = public;

drop trigger if exists trg_guard_profile_sensitive_columns on public.profiles;
create trigger trg_guard_profile_sensitive_columns
  before update on public.profiles
  for each row execute function public.guard_profile_sensitive_columns();

-- Scrub any legacy plaintext password values if cohort_name exists
do $$ begin
  update public.profiles set cohort_name = null where cohort_name is not null;
exception when undefined_column then null;
end $$;

alter table campuses enable row level security;
alter table subjects enable row level security;
alter table profiles enable row level security;
alter table teacher_attendance enable row level security;
alter table attendance_audit_logs enable row level security;

-- Campuses
drop policy if exists "Authenticated users can read active campuses" on campuses;
create policy "Authenticated users can read active campuses"
  on campuses for select to authenticated
  using (is_active = true);

drop policy if exists "Super admins can manage campuses" on campuses;
create policy "Super admins can manage campuses"
  on campuses for all to authenticated
  using (public.is_super_admin())
  with check (public.is_super_admin());

-- Subjects
drop policy if exists "Authenticated users can read active subjects" on subjects;
create policy "Authenticated users can read active subjects"
  on subjects for select to authenticated
  using (is_active = true);

drop policy if exists "Super admins can manage subjects" on subjects;
create policy "Super admins can manage subjects"
  on subjects for all to authenticated
  using (public.is_super_admin())
  with check (public.is_super_admin());

-- Profiles: Teachers only read/update own safe fields; Super Admin manages all
drop policy if exists "Users can read profiles" on profiles;
drop policy if exists "Users can read own profile" on profiles;
drop policy if exists "Authenticated users can read profiles" on profiles;
create policy "Users can read own profile"
  on profiles for select to authenticated
  using (id = auth.uid() or public.is_super_admin());

drop policy if exists "Users can update own profile" on profiles;
create policy "Users can update own profile"
  on profiles for update to authenticated
  using (id = auth.uid())
  with check (id = auth.uid());

drop policy if exists "Super admins can manage profiles" on profiles;
drop policy if exists "Super admins can insert profiles" on profiles;
drop policy if exists "Super admins can update profiles" on profiles;
drop policy if exists "Super admins can delete profiles" on profiles;
create policy "Super admins can manage profiles"
  on profiles for all to authenticated
  using (public.is_super_admin())
  with check (public.is_super_admin());

-- Teacher Attendance
drop policy if exists "Teachers view own attendance" on teacher_attendance;
create policy "Teachers view own attendance"
  on teacher_attendance for select to authenticated
  using (
    teacher_id = auth.uid() or
    public.is_super_admin()
  );

drop policy if exists "Teachers manage own attendance" on teacher_attendance;
drop policy if exists "Teachers can insert own attendance" on teacher_attendance;
drop policy if exists "Teachers can update own attendance" on teacher_attendance;
drop policy if exists "Super admins can delete attendance" on teacher_attendance;
drop policy if exists "Super admins manage all attendance" on teacher_attendance;
drop policy if exists "Teachers insert own attendance" on teacher_attendance;
drop policy if exists "Teachers update own non-overridden attendance" on teacher_attendance;

create policy "Super admins manage all attendance"
  on teacher_attendance for all to authenticated
  using (public.is_super_admin())
  with check (public.is_super_admin());

-- Audit logs
drop policy if exists "Super admins can view audit logs" on attendance_audit_logs;
create policy "Super admins can view audit logs"
  on attendance_audit_logs for select to authenticated
  using (public.is_super_admin());

drop policy if exists "Super admins can insert audit logs" on attendance_audit_logs;
create policy "Super admins can insert audit logs"
  on attendance_audit_logs for insert to authenticated
  with check (public.is_super_admin());

-- ----------------------------------------------------------------------------
-- 10. SEED DEFAULT CAMPUS, SUBJECTS & PROVISION DEFAULT USERS
-- ----------------------------------------------------------------------------

-- Insert Campus with exact coordinates and 100m Geofence Radius (recommended minimum for Android GPS)
insert into campuses (id, name, address, latitude, longitude, radius_meters, is_active)
values (
  '11111111-1111-1111-1111-111111111111',
  'Islamic Centre of Dawah and Learning (ICDL Main Campus)',
  'Campus Grounds',
  34.0679323492155,
  74.79117616378346,
  100.0,
  true
) on conflict (id) do update set
  latitude = 34.0679323492155,
  longitude = 74.79117616378346,
  radius_meters = 100.0,
  name = 'Islamic Centre of Dawah and Learning (ICDL Main Campus)';

-- Seed 3 Core Templates (rest created dynamically by Super Admin)
insert into subjects (name, code, department, description, is_active) values
  ('Al-Qur''an & Tajweed', 'QRN-101', 'Islamic Studies', 'Holy Quran recitation, tajweed rules and memorization', true),
  ('Hadith & Sunnah', 'HDT-102', 'Islamic Studies', 'Prophetic traditions and sciences of hadith', true),
  ('Arabic Language & Grammar', 'ARB-103', 'Languages', 'Classical and conversational Arabic syntax and vocabulary', true)
on conflict (name) do nothing;

-- Provision Super Admin: ADMIN-001 / admin@icdl.org
do $$
declare
  v_admin_id uuid := '217926a7-b925-42cd-aa45-b1b4a169710c';
  v_email text := 'admin@icdl.org';
  v_hashed_pw text := crypt('ICDL#Admin$ecure*2026!', gen_salt('bf'));
begin
  if not exists (select 1 from auth.users where lower(email) = v_email) then
    insert into auth.users (
      id, instance_id, aud, role, email, encrypted_password,
      email_confirmed_at, recovery_sent_at, last_sign_in_at,
      raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
      confirmation_token, email_change, email_change_token_new, recovery_token
    ) values (
      v_admin_id, '00000000-0000-0000-0000-000000000000',
      'authenticated', 'authenticated', v_email, v_hashed_pw,
      now(), null, now(),
      '{"provider": "email", "providers": ["email"]}'::jsonb,
      '{"full_name": "System Super Admin", "role": "super_admin"}'::jsonb,
      now(), now(), '', '', '', ''
    );

    begin
      insert into auth.identities (
        id, user_id, identity_data, provider, provider_id,
        last_sign_in_at, created_at, updated_at
      ) values (
        v_admin_id::text, v_admin_id,
        jsonb_build_object('sub', v_admin_id::text, 'email', v_email),
        'email', v_email, now(), now(), now()
      );
    exception when others then null;
    end;
  else
    update auth.users
    set encrypted_password = coalesce(nullif(encrypted_password, ''), v_hashed_pw),
        email_confirmed_at = coalesce(email_confirmed_at, now()),
        confirmation_token = coalesce(confirmation_token, ''),
        email_change = coalesce(email_change, ''),
        email_change_token_new = coalesce(email_change_token_new, ''),
        recovery_token = coalesce(recovery_token, ''),
        updated_at = now()
    where lower(email) = v_email;

    select id into v_admin_id from auth.users where lower(email) = v_email;
  end if;

  insert into public.profiles (
    id, issued_id, email, full_name, role, campus_id, department, is_active
  ) values (
    v_admin_id, 'ADMIN-001', v_email, 'System Super Admin', 'super_admin',
    '11111111-1111-1111-1111-111111111111', 'Executive Administration', true
  ) on conflict (id) do update set
    issued_id = 'ADMIN-001',
    email = v_email,
    full_name = 'System Super Admin',
    role = 'super_admin',
    is_active = true,
    updated_at = now();
end $$;

-- Provision Default Teacher: T-1001 / teacher@icdl.org
do $$
declare
  v_teacher_id uuid := '7e3b5e4a-1a2b-4c3d-8e5f-9a0b1c2d3e4f';
  v_email text := 'teacher@icdl.org';
  v_hashed_pw text := crypt('ICDL#Teacher$ecure*2026!', gen_salt('bf'));
begin
  if not exists (select 1 from auth.users where lower(email) = v_email) then
    insert into auth.users (
      id, instance_id, aud, role, email, encrypted_password,
      email_confirmed_at, recovery_sent_at, last_sign_in_at,
      raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
      confirmation_token, email_change, email_change_token_new, recovery_token
    ) values (
      v_teacher_id, '00000000-0000-0000-0000-000000000000',
      'authenticated', 'authenticated', v_email, v_hashed_pw,
      now(), null, now(),
      '{"provider": "email", "providers": ["email"]}'::jsonb,
      '{"full_name": "Ustadh Tariq Al-Mansoor", "role": "teacher"}'::jsonb,
      now(), now(), '', '', '', ''
    );

    begin
      insert into auth.identities (
        id, user_id, identity_data, provider, provider_id,
        last_sign_in_at, created_at, updated_at
      ) values (
        v_teacher_id::text, v_teacher_id,
        jsonb_build_object('sub', v_teacher_id::text, 'email', v_email),
        'email', v_email, now(), now(), now()
      );
    exception when others then null;
    end;
  else
    update auth.users
    set encrypted_password = coalesce(nullif(encrypted_password, ''), v_hashed_pw),
        email_confirmed_at = coalesce(email_confirmed_at, now()),
        confirmation_token = coalesce(confirmation_token, ''),
        email_change = coalesce(email_change, ''),
        email_change_token_new = coalesce(email_change_token_new, ''),
        recovery_token = coalesce(recovery_token, ''),
        updated_at = now()
    where lower(email) = v_email;

    select id into v_teacher_id from auth.users where lower(email) = v_email;
  end if;

  insert into public.profiles (
    id, issued_id, email, full_name, role, campus_id, department, assigned_classes, is_active
  ) values (
    v_teacher_id, 'T-1001', v_email, 'Ustadh Tariq Al-Mansoor', 'teacher',
    '11111111-1111-1111-1111-111111111111', 'Islamic Studies',
    array['Al-Qur''an & Tajweed', 'Hadith & Sunnah', 'Arabic Language & Grammar'],
    true
  ) on conflict (id) do update set
    issued_id = 'T-1001',
    email = v_email,
    full_name = 'Ustadh Tariq Al-Mansoor',
    role = 'teacher',
    department = 'Islamic Studies',
    assigned_classes = array['Al-Qur''an & Tajweed', 'Hadith & Sunnah', 'Arabic Language & Grammar'],
    is_active = true,
    updated_at = now();
end $$;


-- =============================================================================
-- 6. TIMETABLE & CLASS SCHEDULES
-- =============================================================================
create table if not exists public.timetable_schedules (
  id uuid primary key default gen_random_uuid(),
  teacher_id uuid not null references public.profiles(id) on delete cascade,
  teacher_name text not null,
  teacher_issued_id text,
  subject_name text not null,
  subject_code text,
  day_of_week text not null default 'Monday - Thursday',
  start_time text not null default '09:00 AM',
  end_time text not null default '10:30 AM',
  room text not null default 'Main Darsgah',
  created_at timestamptz default now()
);

alter table public.timetable_schedules enable row level security;

drop policy if exists "timetable_schedules_read" on public.timetable_schedules;
create policy "timetable_schedules_read"
  on public.timetable_schedules for select to authenticated
  using (teacher_id = auth.uid() or public.is_super_admin());

drop policy if exists "timetable_schedules_admin_write" on public.timetable_schedules;
create policy "timetable_schedules_admin_write"
  on public.timetable_schedules for all to authenticated
  using (public.get_my_role() = 'super_admin')
  with check (public.get_my_role() = 'super_admin');

-- Repair ALL previously created auth.users, auth.identities, and profiles so existing users sign in reliably
update auth.users
set email = lower(trim(email)),
    confirmation_token = coalesce(confirmation_token, ''),
    email_change = coalesce(email_change, ''),
    email_change_token_new = coalesce(email_change_token_new, ''),
    recovery_token = coalesce(recovery_token, ''),
    raw_app_meta_data = coalesce(raw_app_meta_data, '{"provider": "email", "providers": ["email"]}'::jsonb),
    email_confirmed_at = coalesce(email_confirmed_at, now())
where email is not null;

do $$ begin
  update auth.users
  set email_change_token_current = coalesce(email_change_token_current, ''),
      phone_change = coalesce(phone_change, ''),
      phone_change_token = coalesce(phone_change_token, ''),
      reauthentication_token = coalesce(reauthentication_token, ''),
      is_sso_user = coalesce(is_sso_user, false),
      is_anonymous = coalesce(is_anonymous, false)
  where email is not null;
exception when undefined_column then null;
end $$;

update auth.identities i
set identity_data = coalesce(i.identity_data, '{}'::jsonb) ||
      jsonb_build_object('sub', u.id::text, 'email', lower(trim(u.email)), 'email_verified', true),
    updated_at = now()
from auth.users u
where i.user_id = u.id
  and i.provider = 'email'
  and u.email is not null;

do $$
declare
  r record;
  v_default_campus uuid := '11111111-1111-1111-1111-111111111111';
begin
  for r in
    select u.id,
           lower(trim(u.email)) as email,
           nullif(upper(trim(coalesce(u.raw_user_meta_data->>'issued_id', ''))), '') as meta_issued_id
    from auth.users u
    inner join public.profiles p on p.id = u.id
    where u.email is not null
  loop
    if not exists (
      select 1 from auth.identities i where i.user_id = r.id and i.provider = 'email'
    ) then
      begin
        insert into auth.identities (
          id, user_id, identity_data, provider, provider_id,
          last_sign_in_at, created_at, updated_at
        ) values (
          gen_random_uuid(), r.id,
          jsonb_build_object('sub', r.id::text, 'email', r.email, 'email_verified', true, 'phone_verified', false),
          'email', r.id::text, now(), now(), now()
        );
      exception when others then null;
      end;
    end if;

    update public.profiles
    set email = lower(trim(coalesce(nullif(profiles.email, ''), r.email))),
        issued_id = coalesce(nullif(upper(trim(profiles.issued_id)), ''), r.meta_issued_id),
        is_active = coalesce(profiles.is_active, true),
        updated_at = now()
    where id = r.id;
  end loop;
end $$;

-- =============================================================================
-- 7. PUBLIC APK RELEASES STORAGE BUCKET (OPTIONAL DIRECT WEB DOWNLOAD HOSTING)
-- =============================================================================
insert into storage.buckets (id, name, public)
values ('downloads', 'downloads', true)
on conflict (id) do update set public = true;

drop policy if exists "downloads_public_read" on storage.objects;
create policy "downloads_public_read"
  on storage.objects for select to anon, authenticated
  using (bucket_id = 'downloads');

drop policy if exists "downloads_admin_write" on storage.objects;
create policy "downloads_admin_write"
  on storage.objects for all to authenticated
  using (bucket_id = 'downloads' and public.get_my_role() = 'super_admin')
  with check (bucket_id = 'downloads' and public.get_my_role() = 'super_admin');

-- =============================================================================
-- 8. REALTIME ATTENDANCE PUBLICATION (ADMIN LIVE NOTIFICATIONS)
-- =============================================================================
alter table public.teacher_attendance replica identity full;
do $$ begin
  alter publication supabase_realtime add table public.teacher_attendance;
exception when duplicate_object then null;
end $$;

alter table public.timetable_schedules replica identity full;
do $$ begin
  alter publication supabase_realtime add table public.timetable_schedules;
exception when duplicate_object then null;
end $$;

do $$ begin
  alter publication supabase_realtime add table public.profiles;
exception when duplicate_object then null;
end $$;

-- =============================================================================
-- 9. PER-CLASS DAILY SHIFTWISE CHECK-IN & CHECK-OUT (ADDITIVE ADVANCEMENTS)
-- =============================================================================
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
  is_flagged boolean not null default false,
  flagged_at timestamptz,
  flagged_reason text,
  flag_notified_at timestamptz,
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

create index if not exists idx_class_att_teacher_date on public.class_attendance(teacher_id, date);
create index if not exists idx_class_att_date on public.class_attendance(date);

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

    if v_now_mins > least(v_start_mins + 15, v_end_mins - 11) then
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
      'message', 'Checked in! Remember to Check Out at class end to mark Present.'
    );
  end if;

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

  if v_method = 'auto_campus_checkout' then
    if v_now_mins < v_end_mins then
      return jsonb_build_object('success', false, 'code', 'outside_window', 'message', 'Auto Check-Out runs once scheduled shift end time is reached.');
    end if;
  elsif v_now_mins < greatest(0, v_end_mins - 10) then
    return jsonb_build_object('success', false, 'code', 'outside_window', 'message', 'Check-Out opens 10 minutes before class ends.');
  end if;

  if v_now_mins > least(1439, v_end_mins + 30) then
    return jsonb_build_object('success', false, 'code', 'window_closed', 'message', 'Class Check-Out deadline (30m after shift end) passed and shift is flagged. Contact Super Admin.');
  end if;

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

revoke all on function public.teacher_class_action(uuid, text, uuid, double precision, double precision, double precision, text, boolean) from public, anon;
grant execute on function public.teacher_class_action(uuid, text, uuid, double precision, double precision, double precision, text, boolean) to authenticated;

revoke all on function public.admin_override_class_attendance(uuid, uuid, date, text, text) from public, anon;
grant execute on function public.admin_override_class_attendance(uuid, uuid, date, text, text) to authenticated;



-- ============================================================================
-- CLOSED-APP WEB PUSH SUBSCRIPTIONS & DISPATCH LOG (ADDITIVE)
-- ============================================================================
create table if not exists public.push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  role text not null default 'teacher',
  provider text not null default 'webpush' check (provider in ('webpush', 'fcm', 'hms', 'apns')),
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

create table if not exists public.push_dispatch_log (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  timetable_entry_id uuid not null references public.timetable_schedules(id) on delete cascade,
  reminder_date date not null,
  reminder_type text not null check (reminder_type in ('checkin', 'checkout_open', 'checkout', 'checkout_flagged')),
  sent_at timestamptz not null default now(),
  unique (user_id, timetable_entry_id, reminder_date, reminder_type)
);

alter table public.push_dispatch_log enable row level security;

create table if not exists public.push_worker_config (
  id integer primary key check (id = 1),
  cron_secret text not null,
  updated_at timestamptz not null default now()
);

alter table public.push_worker_config enable row level security;


-- Shift window rules & 30m overdue checkout sweeper RPCs (Phase 1)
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

revoke all on function public.icdl_shift_window_rules() from public;
grant execute on function public.icdl_shift_window_rules() to anon, authenticated, service_role;

revoke all on function public.sweep_overdue_class_checkouts(text) from public;
grant execute on function public.sweep_overdue_class_checkouts(text) to anon, authenticated, service_role;

revoke all on function public.get_unnotified_flagged_class_jobs(text) from public;
grant execute on function public.get_unnotified_flagged_class_jobs(text) to anon, authenticated, service_role;

revoke all on function public.mark_flagged_class_notified(uuid[], text) from public;
grant execute on function public.mark_flagged_class_notified(uuid[], text) to anon, authenticated, service_role;

-- Phase 2: Hashed Device Tokens & Background Auto Check-Out RPC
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
  on conflict (token_hash) do update set user_id = v_user_id, platform = excluded.platform;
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
    return jsonb_build_object('success', false, 'code', 'mock_location_rejected', 'message', 'Mock GPS detected.');
  end if;
  if v_clean_hash !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('success', false, 'code', 'unauthorized', 'message', 'Invalid device token.');
  end if;
  select id into v_token_id from public.device_checkout_tokens where user_id = p_teacher_id and token_hash = v_clean_hash;
  if not found then
    return jsonb_build_object('success', false, 'code', 'unauthorized', 'message', 'Unregistered device token.');
  end if;
  if not exists (select 1 from public.profiles where id = p_teacher_id and is_active = true) then
    return jsonb_build_object('success', false, 'code', 'inactive', 'message', 'Account is inactive.');
  end if;
  if p_lat is null or p_lng is null or p_lat < -90 or p_lat > 90 or p_lng < -180 or p_lng > 180 then
    return jsonb_build_object('success', false, 'code', 'location_unavailable', 'message', 'Invalid GPS coordinates.');
  end if;
  select * into v_existing from public.class_attendance where timetable_entry_id = p_timetable_entry_id and teacher_id = p_teacher_id and date = v_today for update;
  if not found then
    return jsonb_build_object('success', false, 'code', 'not_checked_in', 'message', 'No checked-in record found today.');
  end if;
  if v_existing.is_admin_override or v_existing.status = 'L' then
    return jsonb_build_object('success', false, 'code', 'locked', 'message', 'Attendance locked by admin override or leave.');
  end if;
  if v_existing.status = 'P' then
    return jsonb_build_object('success', true, 'code', 'already_completed', 'status', 'P', 'check_out_time', v_existing.check_out_time, 'verification_method', v_existing.verification_method);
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
  select is_inside, distance_meters, radius_meters into v_inside, v_distance, v_radius from public.check_campus_proximity(v_campus_id, p_lat, p_lng);
  if p_accuracy_meters is not null and p_accuracy_meters > greatest(80.0, coalesce(v_radius, 100.0) * 1.5) then
    return jsonb_build_object('success', false, 'code', 'poor_accuracy', 'accuracy_meters', p_accuracy_meters);
  end if;
  if not v_inside then
    return jsonb_build_object('success', false, 'code', 'not_on_campus', 'distance_meters', v_distance, 'accuracy_meters', p_accuracy_meters);
  end if;
  update public.class_attendance
  set status = 'P', check_out_time = v_verified_at, check_out_lat = p_lat, check_out_lng = p_lng,
      check_out_distance_meters = v_distance, check_out_accuracy_meters = p_accuracy_meters,
      verification_method = 'auto_campus_checkout', is_flagged = false, flagged_at = null,
      flagged_reason = null, flag_notified_at = null, updated_at = now()
  where id = v_existing.id;
  update public.device_checkout_tokens set last_used_at = now() where id = v_token_id;
  return jsonb_build_object('success', true, 'code', 'checked_out', 'status', 'P', 'attendance_id', v_existing.id,
    'check_out_time', v_verified_at, 'distance_meters', v_distance, 'accuracy_meters', p_accuracy_meters,
    'verification_method', 'auto_campus_checkout');
end;
$$;

revoke all on function public.register_auto_checkout_token(text, text) from public, anon;
grant execute on function public.register_auto_checkout_token(text, text) to authenticated;

revoke all on function public.auto_campus_checkout_device(uuid, uuid, text, double precision, double precision, double precision, boolean, text) from public;
grant execute on function public.auto_campus_checkout_device(uuid, uuid, text, double precision, double precision, double precision, boolean, text) to anon, authenticated, service_role;
