DO $migration$
BEGIN
    EXECUTE $ddl$
        CREATE OR REPLACE FUNCTION public.guard_conversation_updates()
        RETURNS trigger
        LANGUAGE plpgsql
        SET search_path = ''
        AS $function$
        BEGIN
            IF NEW.id IS DISTINCT FROM OLD.id
               OR NEW.type IS DISTINCT FROM OLD.type
               OR NEW.user1_id IS DISTINCT FROM OLD.user1_id
               OR NEW.user2_id IS DISTINCT FROM OLD.user2_id
               OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
                RAISE EXCEPTION 'Conversation identity and participants cannot be changed';
            END IF;

            NEW.updated_at := now();
            RETURN NEW;
        END;
        $function$;
    $ddl$;

    EXECUTE $ddl$
        CREATE OR REPLACE FUNCTION public.guard_message_updates()
        RETURNS trigger
        LANGUAGE plpgsql
        SET search_path = ''
        AS $function$
        BEGIN
            IF NEW.id IS DISTINCT FROM OLD.id
               OR NEW.conversation_id IS DISTINCT FROM OLD.conversation_id
               OR NEW.sender_id IS DISTINCT FROM OLD.sender_id
               OR NEW.body IS DISTINCT FROM OLD.body
               OR NEW.created_at IS DISTINCT FROM OLD.created_at
               OR (OLD.is_read IS TRUE AND NEW.is_read IS FALSE) THEN
                RAISE EXCEPTION 'Message content and identity cannot be changed, and read receipts cannot be reversed';
            END IF;

            IF NEW.is_read IS TRUE THEN
                NEW.read_at := COALESCE(NEW.read_at, now());
            ELSE
                NEW.read_at := NULL;
            END IF;

            RETURN NEW;
        END;
        $function$;
    $ddl$;

    EXECUTE $ddl$
        CREATE OR REPLACE FUNCTION public.is_conversation_participant(
            p_conversation_id uuid,
            p_user_id uuid DEFAULT auth.uid()
        )
        RETURNS boolean
        LANGUAGE sql
        STABLE
        SECURITY DEFINER
        SET search_path = ''
        AS $function$
            SELECT EXISTS (
                SELECT 1
                FROM public.conversation_participants AS cp
                WHERE cp.conversation_id = p_conversation_id
                  AND cp.user_id = p_user_id
            );
        $function$;
    $ddl$;

    EXECUTE $ddl$
        CREATE OR REPLACE FUNCTION public.set_profiles_updated_at()
        RETURNS trigger
        LANGUAGE plpgsql
        SET search_path = ''
        AS $function$
        BEGIN
            NEW.updated_at := now();
            RETURN NEW;
        END;
        $function$;
    $ddl$;

    DROP TRIGGER IF EXISTS guard_conversation_updates ON public.conversations;
    CREATE TRIGGER guard_conversation_updates
    BEFORE UPDATE ON public.conversations
    FOR EACH ROW
    EXECUTE FUNCTION public.guard_conversation_updates();

    DROP TRIGGER IF EXISTS guard_message_updates ON public.messages;
    CREATE TRIGGER guard_message_updates
    BEFORE UPDATE ON public.messages
    FOR EACH ROW
    EXECUTE FUNCTION public.guard_message_updates();

    DROP TRIGGER IF EXISTS set_profiles_updated_at ON public.profiles;
    CREATE TRIGGER set_profiles_updated_at
    BEFORE UPDATE ON public.profiles
    FOR EACH ROW
    EXECUTE FUNCTION public.set_profiles_updated_at();

    EXECUTE 'REVOKE ALL ON FUNCTION public.is_conversation_participant(uuid, uuid) FROM PUBLIC, anon, authenticated';

    EXECUTE 'GRANT EXECUTE ON FUNCTION public.is_conversation_participant(uuid, uuid) TO authenticated, service_role';
END;
$migration$;