-- Step 3: Align functions, Realtime publication, storage buckets, and storage policies

-- 1. Align get_group_member_counts() to exclude inactive groups
CREATE OR REPLACE FUNCTION public.get_group_member_counts()
RETURNS TABLE(group_id uuid, member_count bigint)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
  SELECT
    gm.group_id,
    count(*)::bigint AS member_count
  FROM public.group_memberships AS gm
  JOIN public.community_groups AS cg
    ON cg.id = gm.group_id
  WHERE cg.is_active = true
  GROUP BY gm.group_id;
$function$;

-- 2. Align get_or_create_direct_conversation(uuid) to require an accepted connection
CREATE OR REPLACE FUNCTION public.get_or_create_direct_conversation(target_user_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  p_current_user uuid := auth.uid();
  p_u1 uuid;
  p_u2 uuid;
  v_convo_id uuid;
BEGIN
  IF p_current_user IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  IF target_user_id IS NULL OR target_user_id = p_current_user THEN
    RAISE EXCEPTION 'Invalid target user';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.user_connections uc
    WHERE uc.status = 'accepted'
      AND (
        (uc.requester_id = p_current_user AND uc.receiver_id = target_user_id)
        OR (uc.requester_id = target_user_id AND uc.receiver_id = p_current_user)
      )
  ) THEN
    RAISE EXCEPTION 'You can only message an accepted connection';
  END IF;

  IF p_current_user < target_user_id THEN
    p_u1 := p_current_user;
    p_u2 := target_user_id;
  ELSE
    p_u1 := target_user_id;
    p_u2 := p_current_user;
  END IF;

  INSERT INTO public.conversations (type, user1_id, user2_id)
  VALUES ('direct', p_u1, p_u2)
  ON CONFLICT (user1_id, user2_id) DO UPDATE SET updated_at = now()
  RETURNING id INTO v_convo_id;

  INSERT INTO public.conversation_participants (conversation_id, user_id)
  VALUES (v_convo_id, p_u1), (v_convo_id, p_u2)
  ON CONFLICT (conversation_id, user_id) DO NOTHING;

  RETURN v_convo_id;
END;
$function$;

-- 3. Align handle_new_user() to populate username from auth metadata
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  INSERT INTO public.profiles (id, full_name, username)
  VALUES (
    new.id,
    new.raw_user_meta_data ->> 'full_name',
    new.raw_user_meta_data ->> 'username'
  )
  ON CONFLICT (id) DO NOTHING;
  RETURN new;
END;
$function$;

-- 4. Align supabase_realtime publication (only public.messages is subscribed by the app)
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'conversations'
  ) THEN
    ALTER PUBLICATION supabase_realtime DROP TABLE public.conversations;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'messages'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.messages;
  END IF;
END $$;

-- 5. Align storage buckets and file size limits
INSERT INTO storage.buckets (id, name, public, file_size_limit)
VALUES
  ('avatars', 'avatars', true, 2097152),
  ('banners', 'banners', true, 4194304),
  ('message-attachments', 'message-attachments', false, 10485760)
ON CONFLICT (id) DO UPDATE SET
  name = EXCLUDED.name,
  public = EXCLUDED.public,
  file_size_limit = EXCLUDED.file_size_limit;

-- 6. Restore storage.objects RLS policies
DROP POLICY IF EXISTS "Users can upload own avatars" ON storage.objects;
DROP POLICY IF EXISTS "Users can update own avatars" ON storage.objects;
DROP POLICY IF EXISTS "Users can delete own avatars" ON storage.objects;
DROP POLICY IF EXISTS "Users can upload own banners" ON storage.objects;
DROP POLICY IF EXISTS "Users can update own banners" ON storage.objects;
DROP POLICY IF EXISTS "Users can delete own banners" ON storage.objects;
DROP POLICY IF EXISTS "Conversation participants can read message files" ON storage.objects;
DROP POLICY IF EXISTS "Conversation participants can upload message files" ON storage.objects;
DROP POLICY IF EXISTS "Uploaders can update their own message files" ON storage.objects;
DROP POLICY IF EXISTS "Conversation participants can delete message files" ON storage.objects;

CREATE POLICY "Users can upload own avatars"
  ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'avatars'::text
    AND (storage.foldername(name))[1] = (SELECT (auth.uid())::text AS uid)
  );

CREATE POLICY "Users can update own avatars"
  ON storage.objects FOR UPDATE TO authenticated
  USING (
    bucket_id = 'avatars'::text
    AND owner_id = (SELECT (auth.uid())::text AS uid)
  )
  WITH CHECK (
    bucket_id = 'avatars'::text
    AND (storage.foldername(name))[1] = (SELECT (auth.uid())::text AS uid)
  );

CREATE POLICY "Users can delete own avatars"
  ON storage.objects FOR DELETE TO authenticated
  USING (
    bucket_id = 'avatars'::text
    AND owner_id = (SELECT (auth.uid())::text AS uid)
  );

CREATE POLICY "Users can upload own banners"
  ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'banners'::text
    AND (storage.foldername(name))[1] = (SELECT (auth.uid())::text AS uid)
  );

CREATE POLICY "Users can update own banners"
  ON storage.objects FOR UPDATE TO authenticated
  USING (
    bucket_id = 'banners'::text
    AND owner_id = (SELECT (auth.uid())::text AS uid)
  )
  WITH CHECK (
    bucket_id = 'banners'::text
    AND (storage.foldername(name))[1] = (SELECT (auth.uid())::text AS uid)
  );

CREATE POLICY "Users can delete own banners"
  ON storage.objects FOR DELETE TO authenticated
  USING (
    bucket_id = 'banners'::text
    AND owner_id = (SELECT (auth.uid())::text AS uid)
  );

CREATE POLICY "Conversation participants can read message files"
  ON storage.objects FOR SELECT TO authenticated
  USING (
    bucket_id = 'message-attachments'::text
    AND public.is_conversation_participant(((storage.foldername(name))[1])::uuid, auth.uid())
  );

CREATE POLICY "Conversation participants can upload message files"
  ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'message-attachments'::text
    AND public.is_conversation_participant(((storage.foldername(name))[1])::uuid, auth.uid())
    AND EXISTS (
      SELECT 1 FROM public.conversations c
      WHERE c.id = ((storage.foldername(objects.name))[1])::uuid
        AND (c.user1_id = auth.uid() OR c.user2_id = auth.uid())
    )
  );

CREATE POLICY "Uploaders can update their own message files"
  ON storage.objects FOR UPDATE TO authenticated
  USING (
    bucket_id = 'message-attachments'::text
    AND public.is_conversation_participant(((storage.foldername(name))[1])::uuid, auth.uid())
  )
  WITH CHECK (
    bucket_id = 'message-attachments'::text
    AND public.is_conversation_participant(((storage.foldername(name))[1])::uuid, auth.uid())
  );

CREATE POLICY "Conversation participants can delete message files"
  ON storage.objects FOR DELETE TO authenticated
  USING (
    bucket_id = 'message-attachments'::text
    AND public.is_conversation_participant(((storage.foldername(name))[1])::uuid, auth.uid())
  );
