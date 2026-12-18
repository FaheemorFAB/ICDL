-- ============================================================================
-- ICDL PORTAL - SEED USERS & SUBJECTS
-- ============================================================================
-- 1. Super Admin:
--    - Identifier: ADMIN-001 or admin@icdl.org
--    - Password:   ICDL#Admin$ecure*2026!
-- 2. Default Teacher:
--    - Identifier: T-1001 or teacher@icdl.org
--    - Password:   ICDL#Teacher$ecure*2026!
-- ============================================================================

create extension if not exists "pgcrypto";

-- 1. SEED SUPER ADMIN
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
    set encrypted_password = v_hashed_pw,
        email_confirmed_at = coalesce(email_confirmed_at, now()),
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

-- 2. SEED DEFAULT TEACHER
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
    set encrypted_password = v_hashed_pw,
        email_confirmed_at = coalesce(email_confirmed_at, now()),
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

-- 3. SEED INITIAL SUBJECTS & MODULES
insert into public.subjects (name, code, department, description, is_active) values
  ('Al-Qur''an & Tajweed', 'QRN-101', 'Islamic Studies', 'Holy Quran recitation, tajweed rules and hifz memorization', true),
  ('Hadith & Sunnah', 'HDT-102', 'Islamic Studies', 'Prophetic traditions, sciences of hadith and transmission', true),
  ('Arabic Language & Grammar', 'ARB-103', 'Languages', 'Classical and conversational Arabic syntax, morphology, and vocabulary', true),
  ('Fiqh & Jurisprudence', 'FQH-104', 'Islamic Studies', 'Islamic rulings, worship jurisprudence, and transactions', true),
  ('Seerah & Islamic History', 'SRH-105', 'History', 'Life of the Prophet Muhammad (PBUH) and early Islamic eras', true),
  ('Islamic Ethics & Tarbiyah', 'ETH-106', 'Character Building', 'Manners, character building, spirituality and moral conduct', true),
  ('Computer & Digital Literacy', 'ICT-107', 'Technology', 'Digital tools, ICDL skills, spreadsheets, and IT fundamentals', true)
on conflict (name) do nothing;
