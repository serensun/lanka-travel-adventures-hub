-- Run as a database administrator against a database containing an account and security events.
BEGIN;
-- Transactional regression tests. Temporary role assignments are rolled back by the nested exception block.
DO $$
DECLARE test_user uuid; log_count bigint; visible_count bigint; admin_result boolean;
BEGIN
 IF has_table_privilege('anon', 'public.security_logs', 'SELECT') THEN RAISE EXCEPTION 'Visitors must not read logs'; END IF;
 IF has_table_privilege('anon', 'public.security_logs', 'INSERT') OR has_table_privilege('authenticated', 'public.security_logs', 'INSERT') THEN RAISE EXCEPTION 'Visitors and ordinary accounts must not forge logs'; END IF;
 IF NOT has_table_privilege('service_role', 'public.security_logs', 'INSERT') THEN RAISE EXCEPTION 'Server logging must remain available'; END IF;
 IF has_function_privilege('authenticated', 'public.promote_user_to_admin(text)', 'EXECUTE') OR has_function_privilege('anon', 'public.promote_user_to_admin(text)', 'EXECUTE') THEN RAISE EXCEPTION 'Untrusted callers must not promote administrators'; END IF;
 PERFORM set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000000', true);
 EXECUTE 'SET LOCAL ROLE authenticated';
 SELECT public.is_admin() INTO admin_result;
 SELECT count(*) INTO visible_count FROM public.security_logs;
 EXECUTE 'RESET ROLE';
 IF admin_result IS DISTINCT FROM false OR visible_count <> 0 THEN RAISE EXCEPTION 'Ordinary accounts must not see security logs'; END IF;
 SELECT id INTO test_user FROM auth.users ORDER BY created_at LIMIT 1;
 IF test_user IS NULL THEN RAISE EXCEPTION 'Admin access regression test requires an existing account'; END IF;
 SELECT count(*) INTO log_count FROM public.security_logs;
 IF log_count = 0 THEN RAISE EXCEPTION 'Admin read test requires existing security events'; END IF;
 BEGIN
  INSERT INTO public.user_roles(user_id, role) VALUES (test_user, 'admin') ON CONFLICT DO NOTHING;
  PERFORM set_config('request.jwt.claim.sub', test_user::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  SELECT public.is_admin() INTO admin_result;
  SELECT count(*) INTO visible_count FROM public.security_logs;
  EXECUTE 'RESET ROLE';
  IF admin_result IS DISTINCT FROM true OR visible_count <> log_count THEN RAISE EXCEPTION 'Administrators must be able to read all logs'; END IF;
  RAISE EXCEPTION USING ERRCODE = 'P0002', MESSAGE = 'rollback regression fixture';
 EXCEPTION WHEN no_data_found THEN NULL;
 END;
 PERFORM set_config('request.jwt.claim.sub', '', true);
END;
$$;
DO $$
BEGIN
 IF has_table_privilege('anon', 'public.user_roles', 'SELECT') OR has_table_privilege('authenticated', 'public.user_roles', 'SELECT') THEN RAISE EXCEPTION 'Role records must not be directly exposed'; END IF;
 IF has_function_privilege('authenticated', 'public.has_role(uuid, public.app_role)', 'EXECUTE') THEN RAISE EXCEPTION 'Unused privileged helper must not be exposed'; END IF;
END;
$$;
ROLLBACK;
