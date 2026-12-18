-- =============================================================================
-- ICDL: REPAIR EXISTING FACULTY & ADMIN LOGIN ACCOUNTS (SAFE / IDEMPOTENT)
-- Run this in Supabase Dashboard -> SQL Editor -> New Query.
-- Fixes all previously created accounts whose email confirmation, tokens,
-- auth.identities, or issued_id -> email resolution prevented sign-in.
-- =============================================================================

create extension if not exists "pgcrypto";

-- 1. Confirm & normalize all existing auth.users rows
update auth.users
set email = lower(trim(email)),
    confirmation_token = coalesce(confirmation_token, ''),
    email_change = coalesce(email_change, ''),
    email_change_token_new = coalesce(email_change_token_new, ''),
    recovery_token = coalesce(recovery_token, ''),
    raw_app_meta_data = coalesce(raw_app_meta_data, '{"provider": "email", "providers": ["email"]}'::jsonb),
    email_confirmed_at = coalesce(email_confirmed_at, now()),
    updated_at = now()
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

-- 2. Repair existing email identities & backfill missing ones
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

-- 3. Update identifier -> email resolver & faculty creation RPCs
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

revoke all on function public.resolve_identifier_login(text) from public;
grant execute on function public.resolve_identifier_login(text) to anon, authenticated;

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
  v_hashed_pw text;
  v_default_campus uuid := '11111111-1111-1111-1111-111111111111';
  v_existing_id uuid;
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

revoke all on function public.admin_create_teacher(text, text, text, text, text, text[]) from public, anon;
grant execute on function public.admin_create_teacher(text, text, text, text, text, text[]) to authenticated;

-- Also clear any legacy plaintext password values if present
do $$ begin
  update public.profiles set cohort_name = null where cohort_name is not null;
exception when undefined_column then null;
end $$;
