-- ============================================================================
-- ICDL GLOBAL APP UPDATE & ANNOUNCEMENT PUSH RPC (PURELY ADDITIVE)
-- ============================================================================
-- Enables Netlify push cron (`class-reminder-push`) to fan out a global
-- update/announcement alert once per user without requiring a service-role key.
-- ============================================================================

create or replace function public.get_global_announcement_push_jobs(
  p_cron_secret text,
  p_event_key text,
  p_title text,
  p_body text
) returns table (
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
  v_clean_key text := trim(coalesce(p_event_key, ''));
  v_clean_title text := trim(coalesce(p_title, ''));
  v_clean_body text := trim(coalesce(p_body, ''));
begin
  select cron_secret into v_expected from public.push_worker_config where id = 1;
  if v_expected is null or coalesce(p_cron_secret, '') = '' or p_cron_secret <> v_expected then
    raise exception 'Unauthorized push worker request.' using errcode = '42501';
  end if;

  if v_clean_key = '' or v_clean_title = '' or v_clean_body = '' then
    return;
  end if;

  return query
  select
    ps.id,
    coalesce(ps.provider, 'webpush'),
    ps.endpoint,
    ps.device_token,
    ps.p256dh,
    ps.auth,
    ps.user_id,
    v_clean_key,
    v_clean_title,
    v_clean_body
  from public.push_subscriptions ps
  join public.profiles p on p.id = ps.user_id and p.is_active = true
  where ps.enabled = true
    and not exists (
      select 1 from public.push_event_dispatch_log dl
      where dl.user_id = ps.user_id
        and dl.event_key = v_clean_key
    );
end;
$$;

revoke all on function public.get_global_announcement_push_jobs(text, text, text, text) from public;
grant execute on function public.get_global_announcement_push_jobs(text, text, text, text) to anon, authenticated;
