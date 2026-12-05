CREATE TYPE public.app_role AS ENUM ('admin', 'user');
CREATE TABLE public.user_roles (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
 role public.app_role NOT NULL DEFAULT 'user',
 created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE (user_id, role)
);
GRANT SELECT ON public.user_roles TO authenticated;
GRANT ALL ON public.user_roles TO service_role;
ALTER TABLE public.user_roles ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Users can read their own roles" ON public.user_roles FOR SELECT TO authenticated USING (user_id = auth.uid());
INSERT INTO public.user_roles(user_id, role) SELECT id, 'admin'::public.app_role FROM public.profiles WHERE role = 'admin' ON CONFLICT DO NOTHING;
CREATE OR REPLACE FUNCTION public.has_role(_user_id uuid, _role public.app_role)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$ SELECT EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _user_id AND role = _role); $$;
REVOKE EXECUTE ON FUNCTION public.has_role(uuid, public.app_role) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.has_role(uuid, public.app_role) TO authenticated, service_role;
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$ SELECT EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = auth.uid() AND role = 'admin'::public.app_role); $$;
-- Preserve execution for existing public-scoped booking policies; anonymous callers get false.
GRANT EXECUTE ON FUNCTION public.is_admin() TO anon, authenticated, service_role;
CREATE OR REPLACE FUNCTION public.promote_user_to_admin(user_email text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE target_id uuid;
BEGIN
 SELECT id INTO target_id FROM auth.users WHERE email = user_email;
 IF target_id IS NULL THEN RETURN false; END IF;
 INSERT INTO public.user_roles(user_id, role) VALUES (target_id, 'admin') ON CONFLICT DO NOTHING;
 RETURN true;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.promote_user_to_admin(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.promote_user_to_admin(text) TO service_role;
ALTER TABLE public.security_logs ENABLE ROW LEVEL SECURITY;
ALTER POLICY "Only admin can read security logs" ON public.security_logs TO authenticated USING (public.is_admin());
ALTER POLICY "Service role can insert security logs" ON public.security_logs TO service_role WITH CHECK (true);
REVOKE ALL ON public.security_logs FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.security_logs TO authenticated;
GRANT ALL ON public.security_logs TO service_role;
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