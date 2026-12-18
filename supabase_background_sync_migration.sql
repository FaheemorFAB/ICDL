-- ============================================================================
-- ICDL CLOSED-APP BACKGROUND EVENT SYNC & PUSH MIGRATION
-- ============================================================================
-- Additive & idempotent:
--   1. Adds public.push_event_dispatch_log to deduplicate server-committed
--      event pushes (new/updated shifts, leave reviews, check-ins, check-outs).
--   2. Adds public.sync_device_background_events(...) for the Android APK
--      ClassAlertKeepAliveService to fetch committed timetable changes and
--      real-time attendance/leave events while closed ($0 cost, device-token auth).
--   3. Adds public.get_due_server_event_push_jobs(...) and
--      public.record_server_event_push_results(...) for Netlify cron Web Push.
-- ============================================================================

create table if not exists public.push_event_dispatch_log (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  event_key text not null,
  created_at timestamptz not null default now(),
  unique (user_id, event_key)
);

alter table public.push_event_dispatch_log enable row level security;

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

  if v_role = 'teacher' then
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
      'checkedIn', coalesce(ca.status in ('checked_in', 'P'), false),
      'checkedOut', coalesce(ca.status = 'P' or ca.check_out_time is not null, false)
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
        'title', 'Class Assigned — ' || ts.subject_name,
        'body', ts.start_time || ' - ' || ts.end_time || ' · ' || coalesce(nullif(trim(ts.room), ''), 'Campus') || ' (' || ts.day_of_week || ')',
        'channel', 'icdl_class_assignments'
      ) as ev
      from public.timetable_schedules ts
      where ts.teacher_id = p_user_id
        and coalesce(ts.created_at, now()) > v_since

      union all

      select jsonb_build_object(
        'event_key', 'leave_' || ta.id::text || '_' || ta.leave_status,
        'title', case when ta.leave_status = 'approved' then 'Leave Request Approved' else 'Leave Request Declined' end,
        'body', 'Your leave request for ' || to_char(ta.date, 'DD Mon') || ' was ' || ta.leave_status || '.',
        'channel', 'icdl_class_assignments'
      ) as ev
      from public.teacher_attendance ta
      where ta.teacher_id = p_user_id
        and ta.leave_status in ('approved', 'declined')
        and ta.leave_reviewed_at is not null
        and ta.leave_reviewed_at > v_since

      union all

      select jsonb_build_object(
        'event_key', 'flagged_' || ca.id::text,
        'title', 'Shift Flagged — ' || ca.subject_name,
        'body', coalesce(ca.flagged_reason, 'Check-Out missing after shift end. Contact Super Admin.'),
        'channel', 'icdl_class_reminders'
      ) as ev
      from public.class_attendance ca
      where ca.teacher_id = p_user_id
        and ca.date = v_today
        and ca.is_flagged = true
        and coalesce(ca.flagged_at, ca.updated_at) > v_since
    ) q;
  else
    -- super_admin background events committed on server
    select coalesce(jsonb_agg(ev), '[]'::jsonb)
    into v_events
    from (
      select jsonb_build_object(
        'event_key', 'adm_daily_' || ta.id::text || '_' || ta.status::text || '_' || ta.leave_status,
        'title', case
          when ta.leave_status = 'pending' then 'Leave Request — ' || coalesce(p.full_name, 'Faculty')
          else 'Attendance Marked — ' || coalesce(p.full_name, 'Faculty')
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
        'event_key', 'adm_cls_' || ca.id::text || '_' || ca.status || '_' || coalesce(ca.is_flagged::text, 'f'),
        'title', case
          when ca.is_flagged then 'Flagged Shift — ' || coalesce(p.full_name, 'Faculty')
          when ca.status = 'P' then 'Class Check-Out — ' || coalesce(p.full_name, 'Faculty')
          else 'Class Check-In — ' || coalesce(p.full_name, 'Faculty')
        end,
        'body', ca.subject_name || ' · ' || ca.scheduled_start || ' - ' || ca.scheduled_end ||
          case when ca.is_flagged then ' (Check-Out missing)' else '' end,
        'channel', 'icdl_admin_attendance'
      ) as ev
      from public.class_attendance ca
      left join public.profiles p on p.id = ca.teacher_id
      where ca.date = v_today
        and (
          (ca.status = 'checked_in' and coalesce(ca.check_in_time, ca.updated_at) > v_since)
          or (ca.status = 'P' and coalesce(ca.check_out_time, ca.updated_at) > v_since)
          or (ca.is_flagged = true and coalesce(ca.flagged_at, ca.updated_at) > v_since)
        )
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
    -- Teacher: newly created class shifts in the last 20m
    select
      ts.teacher_id as target_uid,
      'shift_new_' || ts.id::text as ev_key,
      'Class Assigned — ' || ts.subject_name as ev_title,
      ts.start_time || ' - ' || ts.end_time || ' · ' || coalesce(nullif(trim(ts.room), ''), 'Campus') || ' (' || ts.day_of_week || ')' as ev_body
    from public.timetable_schedules ts
    where coalesce(ts.created_at, now()) >= v_cutoff

    union all

    -- Teacher: leave decision
    select
      ta.teacher_id as target_uid,
      'leave_' || ta.id::text || '_' || ta.leave_status as ev_key,
      case when ta.leave_status = 'approved' then 'Leave Request Approved' else 'Leave Request Declined' end as ev_title,
      'Your leave request for ' || to_char(ta.date, 'DD Mon') || ' was ' || ta.leave_status || '.' as ev_body
    from public.teacher_attendance ta
    where ta.leave_status in ('approved', 'declined')
      and ta.leave_reviewed_at is not null
      and ta.leave_reviewed_at >= v_cutoff

    union all

    -- Super Admin: teacher check-in & check-out & leave requests
    select
      adm.id as target_uid,
      'adm_cls_' || ca.id::text || '_' || ca.status as ev_key,
      case when ca.status = 'P' then 'Class Check-Out — ' || coalesce(p.full_name, 'Faculty') else 'Class Check-In — ' || coalesce(p.full_name, 'Faculty') end as ev_title,
      ca.subject_name || ' · ' || ca.scheduled_start || ' - ' || ca.scheduled_end as ev_body
    from public.class_attendance ca
    left join public.profiles p on p.id = ca.teacher_id
    cross join (
      select id from public.profiles where role = 'super_admin' and is_active = true
    ) adm
    where ca.date = v_today
      and ca.status in ('checked_in', 'P')
      and coalesce(ca.check_out_time, ca.check_in_time, ca.updated_at) >= v_cutoff

    union all

    select
      adm.id as target_uid,
      'adm_leave_' || ta.id::text as ev_key,
      'Leave Request — ' || coalesce(p.full_name, 'Faculty') as ev_title,
      coalesce(nullif(trim(ta.leave_reason), ''), 'Leave request submitted.') as ev_body
    from public.teacher_attendance ta
    left join public.profiles p on p.id = ta.teacher_id
    cross join (
      select id from public.profiles where role = 'super_admin' and is_active = true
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

create or replace function public.record_server_event_push_results(
  p_cron_secret text,
  p_sent jsonb default '[]'::jsonb
) returns jsonb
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
    insert into public.push_event_dispatch_log (user_id, event_key)
    values ((v_elem->>'user_id')::uuid, v_elem->>'event_key')
    on conflict (user_id, event_key) do nothing;
    v_inserted := v_inserted + 1;
  end loop;

  return jsonb_build_object('success', true, 'recorded', v_inserted);
end;
$$;

revoke all on function public.sync_device_background_events(uuid, text, bigint, text) from public;
grant execute on function public.sync_device_background_events(uuid, text, bigint, text) to anon, authenticated;

revoke all on function public.get_due_server_event_push_jobs(text) from public;
grant execute on function public.get_due_server_event_push_jobs(text) to anon, authenticated;

revoke all on function public.record_server_event_push_results(text, jsonb) from public;
grant execute on function public.record_server_event_push_results(text, jsonb) to anon, authenticated;
