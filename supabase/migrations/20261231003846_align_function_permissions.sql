DO $migration$
BEGIN
    -- Group counts: authenticated users and service role only.
    EXECUTE 'REVOKE ALL ON FUNCTION public.get_group_member_counts() FROM PUBLIC, anon, authenticated';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.get_group_member_counts() TO authenticated, service_role';

    -- Direct conversations: authenticated users and service role only.
    EXECUTE 'REVOKE ALL ON FUNCTION public.get_or_create_direct_conversation(uuid) FROM PUBLIC, anon, authenticated';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.get_or_create_direct_conversation(uuid) TO authenticated, service_role';

    -- Auth trigger function: prevent direct execution by application roles.
    EXECUTE 'REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.handle_new_user() TO service_role';

    -- Profile activity protection: prevent direct execution by application roles.
    EXECUTE 'REVOKE ALL ON FUNCTION public.prevent_profile_stat_edits() FROM PUBLIC, anon, authenticated';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.prevent_profile_stat_edits() TO service_role';
END;
$migration$;