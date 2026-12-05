# Architecture rules

- Resolve administrator privileges from protected `public.user_roles` through the server-side `is_admin()` function, never from profile fields; this prevents profile edits from elevating access while preserving existing booking policies.
- Keep role records and the unused `has_role` helper service-only; the website does not require direct role-table access.
- Allow authenticated administrators to read security logs and only service-role processes to write them; this preserves monitoring without permitting forged events.
- Maintain transactional SQL access tests in `supabase/tests`; roll back temporary administrator assignments so verification never grants lasting privileges.