-- ============================================================================
-- ICDL Attendance Portal — Global Shift Templates & 5 Class Rooms Migration
-- ============================================================================
-- Adds configurable global shift templates (Fajr, Asr, Maghrib + custom names)
-- so Super Admin changes to shift names or start/end times apply globally across
-- all staff schedules. Also sets canonical default rooms (Library Hall, Room 1-4).
-- Safe to run multiple times (idempotent).
-- ============================================================================

-- 1. Create public.shift_templates table
create table if not exists public.shift_templates (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  start_time text not null,
  end_time text not null,
  start_minutes integer not null,
  end_minutes integer not null,
  sort_order integer not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_shift_templates_sort
  on public.shift_templates (is_active, sort_order, start_minutes);

alter table public.shift_templates enable row level security;

drop policy if exists "Authenticated view shift templates" on public.shift_templates;
create policy "Authenticated view shift templates"
  on public.shift_templates for select to authenticated
  using (true);

drop policy if exists "Super admins manage shift templates" on public.shift_templates;
create policy "Super admins manage shift templates"
  on public.shift_templates for all to authenticated
  using (public.is_super_admin())
  with check (public.is_super_admin());

do $$ begin
  alter publication supabase_realtime add table public.shift_templates;
exception when duplicate_object then null;
end $$;

-- 2. Seed canonical 3 shifts if table is empty (Fajr, Asr, Maghrib)
insert into public.shift_templates (name, start_time, end_time, start_minutes, end_minutes, sort_order, is_active)
select v.name, v.start_time, v.end_time, v.start_minutes, v.end_minutes, v.sort_order, true
from (
  values
    ('Fajr',    '04:00 AM', '08:00 AM', 240,  480,  0),
    ('Asr',     '03:00 PM', '05:30 PM', 900,  1050, 1),
    ('Maghrib', '05:30 PM', '08:00 PM', 1050, 1200, 2)
) as v(name, start_time, end_time, start_minutes, end_minutes, sort_order)
where not exists (select 1 from public.shift_templates where is_active = true);

-- 3. Default room in timetable_schedules uses 'Library Hall'
alter table public.timetable_schedules
  alter column room set default 'Library Hall';

-- 4. RPC: save_global_shift_templates(p_shifts jsonb)
--    Replaces active global shift templates and propagates modified start/end times
--    globally across all matching rows in timetable_schedules and today's class_attendance.
create or replace function public.save_global_shift_templates(
  p_shifts jsonb
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_admin_id uuid := auth.uid();
  v_item jsonb;
  v_idx integer := 0;
  v_id uuid;
  v_name text;
  v_start text;
  v_end text;
  v_old_start text;
  v_old_end text;
  v_start_mins integer;
  v_end_mins integer;
  v_kept_ids uuid[] := '{}'::uuid[];
  v_propagated_count integer := 0;
  v_row_upd integer := 0;
  v_local_now timestamp := now() at time zone 'Asia/Kolkata';
  v_today date := v_local_now::date;
begin
  if not public.is_super_admin() then
    return jsonb_build_object('success', false, 'message', 'Only Super Admin can customize global shift times.');
  end if;

  if p_shifts is null or jsonb_typeof(p_shifts) <> 'array' or jsonb_array_length(p_shifts) = 0 then
    return jsonb_build_object('success', false, 'message', 'At least one shift template is required.');
  end if;

  for v_item in select * from jsonb_array_elements(p_shifts)
  loop
    v_name := left(trim(coalesce(v_item->>'name', '')), 60);
    v_start := trim(coalesce(v_item->>'start_time', ''));
    v_end := trim(coalesce(v_item->>'end_time', ''));
    v_old_start := trim(coalesce(v_item->>'old_start_time', ''));
    v_old_end := trim(coalesce(v_item->>'old_end_time', ''));

    if v_name = '' then
      return jsonb_build_object('success', false, 'message', 'Shift name cannot be empty.');
    end if;

    v_start_mins := public.icdl_parse_time_minutes(v_start);
    v_end_mins := public.icdl_parse_time_minutes(v_end);
    if v_start_mins is null or v_end_mins is null or v_end_mins <= v_start_mins then
      return jsonb_build_object('success', false, 'message', 'End time must be after start time for shift "' || v_name || '".');
    end if;

    v_id := null;
    if coalesce(v_item->>'id', '') ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then
      v_id := (v_item->>'id')::uuid;
    end if;

    if v_id is not null and exists (select 1 from public.shift_templates where id = v_id) then
      update public.shift_templates
      set
        name = v_name,
        start_time = v_start,
        end_time = v_end,
        start_minutes = v_start_mins,
        end_minutes = v_end_mins,
        sort_order = v_idx,
        is_active = true,
        updated_at = now()
      where id = v_id;
    else
      insert into public.shift_templates (
        name, start_time, end_time, start_minutes, end_minutes, sort_order, is_active, updated_at
      ) values (
        v_name, v_start, v_end, v_start_mins, v_end_mins, v_idx, true, now()
      )
      returning id into v_id;
    end if;

    v_kept_ids := array_append(v_kept_ids, v_id);

    -- Propagate updated times globally to existing staff timetable schedules that used the old slot times
    if v_old_start <> '' and v_old_end <> '' and (v_old_start <> v_start or v_old_end <> v_end) then
      update public.timetable_schedules
      set
        start_time = v_start,
        end_time = v_end
      where upper(trim(start_time)) = upper(v_old_start)
        and upper(trim(end_time)) = upper(v_old_end);
      get diagnostics v_row_upd = row_count;
      v_propagated_count := v_propagated_count + v_row_upd;

      update public.class_attendance
      set
        scheduled_start = v_start,
        scheduled_end = v_end,
        scheduled_start_minutes = v_start_mins,
        scheduled_end_minutes = v_end_mins,
        updated_at = now()
      where date >= v_today
        and upper(trim(scheduled_start)) = upper(v_old_start)
        and upper(trim(scheduled_end)) = upper(v_old_end);
    end if;

    v_idx := v_idx + 1;
  end loop;

  -- Deactivate removed templates cleanly
  update public.shift_templates
  set is_active = false, updated_at = now()
  where is_active = true
    and not (id = any(v_kept_ids));

  insert into public.attendance_audit_logs (
    record_id, record_type, changed_by, old_status, new_status, reason
  ) values (
    v_admin_id, 'shift_config', v_admin_id, 'P'::attendance_status, 'P'::attendance_status,
    'Updated global shift presets (' || jsonb_array_length(p_shifts) || ' shifts, ' || v_propagated_count || ' schedules synced)'
  );

  return jsonb_build_object(
    'success', true,
    'count', jsonb_array_length(p_shifts),
    'propagated_schedules', v_propagated_count,
    'templates', (
      select coalesce(jsonb_agg(to_jsonb(st) order by st.sort_order, st.start_minutes), '[]'::jsonb)
      from public.shift_templates st
      where st.is_active = true
    )
  );
end;
$$;

revoke all on function public.save_global_shift_templates(jsonb) from public, anon;
grant execute on function public.save_global_shift_templates(jsonb) to authenticated;
