REVOKE ALL ON public.user_roles FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.user_roles TO service_role;
REVOKE EXECUTE ON FUNCTION public.has_role(uuid, public.app_role) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.has_role(uuid, public.app_role) TO service_role;
DO $$
BEGIN
 IF has_table_privilege('anon', 'public.user_roles', 'SELECT') OR has_table_privilege('authenticated', 'public.user_roles', 'SELECT') THEN RAISE EXCEPTION 'Role records must not be directly exposed'; END IF;
 IF has_function_privilege('authenticated', 'public.has_role(uuid, public.app_role)', 'EXECUTE') THEN RAISE EXCEPTION 'Unused privileged helper must not be exposed'; END IF;
END;
$$;