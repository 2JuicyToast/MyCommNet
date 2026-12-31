-- Step 2: Audit and fix RLS policies, table grants, and shared_profiles view

-- 1. Tighten table privileges for anon, authenticated, and public
REVOKE ALL ON
  public.profiles,
  public.conversations,
  public.conversation_participants,
  public.messages,
  public.message_attachments,
  public.user_connections,
  public.user_preferences,
  public.user_tags,
  public.user_goals,
  public.group_memberships,
  public.community_service_records,
  public.event_attendance
FROM anon, public;

REVOKE ALL ON public.community_groups FROM public;
REVOKE ALL ON public.shared_profiles FROM public;

GRANT SELECT ON public.community_groups TO anon, authenticated;
GRANT SELECT ON public.shared_profiles TO anon, authenticated;

GRANT SELECT, INSERT, UPDATE, DELETE ON
  public.profiles,
  public.conversations,
  public.conversation_participants,
  public.messages,
  public.message_attachments,
  public.user_connections,
  public.user_preferences,
  public.user_tags,
  public.user_goals,
  public.group_memberships,
  public.community_service_records,
  public.event_attendance
TO authenticated;

-- 2. Fix profiles RLS & shared_profiles view (anon cannot read profiles directly)
DROP POLICY IF EXISTS "Allow public reading of basic profiles" ON public.profiles;
DROP POLICY IF EXISTS "Public can view shareable profiles" ON public.profiles;
DROP POLICY IF EXISTS "Users can view their own profile" ON public.profiles;
DROP POLICY IF EXISTS "Authenticated users can view all profiles" ON public.profiles;
DROP POLICY IF EXISTS "Users can insert their own profile" ON public.profiles;
DROP POLICY IF EXISTS "Users can insert own profile" ON public.profiles;
DROP POLICY IF EXISTS "Users can update their own profile" ON public.profiles;
DROP POLICY IF EXISTS "Users can update own profile" ON public.profiles;

CREATE POLICY "Authenticated users can view all profiles"
  ON public.profiles FOR SELECT TO authenticated
  USING (true);

CREATE POLICY "Users can insert own profile"
  ON public.profiles FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = id);

CREATE POLICY "Users can update own profile"
  ON public.profiles FOR UPDATE TO authenticated
  USING (auth.uid() = id)
  WITH CHECK (auth.uid() = id);

-- Recreate shared_profiles without security_invoker so anon can query masked public fields
-- without having direct SELECT access to public.profiles.
CREATE OR REPLACE VIEW public.shared_profiles AS
SELECT
  id,
  COALESCE(
    NULLIF(btrim(username), ''::text),
    'user'::text || substr(replace(id::text, '-'::text, ''::text), 1, 8)
  ) AS username,
  full_name,
  bio,
  avatar_url,
  CASE
    WHEN COALESCE((pass_visibility ->> 'headline'::text)::boolean, true) THEN headline
    ELSE NULL::text
  END AS headline,
  CASE
    WHEN COALESCE((pass_visibility ->> 'intro'::text)::boolean, true) THEN pass_intro
    ELSE NULL::text
  END AS pass_intro,
  CASE
    WHEN COALESCE((pass_visibility ->> 'skills'::text)::boolean, true) THEN selected_skills
    ELSE NULL::text[]
  END AS skills
FROM public.profiles
WHERE username IS NOT NULL;

ALTER VIEW public.shared_profiles RESET (security_invoker);
GRANT SELECT ON public.shared_profiles TO anon, authenticated;

-- 3. Fix conversation_participants RLS (remove tautology & direct-insert bypass)
DROP POLICY IF EXISTS "Participants can view conversation participants" ON public.conversation_participants;
DROP POLICY IF EXISTS "Users can insert participants for conversations they belong to" ON public.conversation_participants;
DROP POLICY IF EXISTS "Users can update their own participant state" ON public.conversation_participants;

CREATE POLICY "Participants can view conversation participants"
  ON public.conversation_participants FOR SELECT TO authenticated
  USING (public.is_conversation_participant(conversation_id, auth.uid()));

CREATE POLICY "Users can update their own participant state"
  ON public.conversation_participants FOR UPDATE TO authenticated
  USING (user_id = auth.uid() AND public.is_conversation_participant(conversation_id, auth.uid()))
  WITH CHECK (user_id = auth.uid() AND public.is_conversation_participant(conversation_id, auth.uid()));

-- 4. Fix conversations RLS (fix cp.conversation_id = cp.id bug & enforce accepted connection on insert)
DROP POLICY IF EXISTS "Participants can view conversations" ON public.conversations;
DROP POLICY IF EXISTS "Participants can update conversations" ON public.conversations;
DROP POLICY IF EXISTS "Users can insert conversations they belong to" ON public.conversations;

CREATE POLICY "Participants can view conversations"
  ON public.conversations FOR SELECT TO authenticated
  USING (public.is_conversation_participant(id, auth.uid()));

CREATE POLICY "Participants can update conversations"
  ON public.conversations FOR UPDATE TO authenticated
  USING (public.is_conversation_participant(id, auth.uid()))
  WITH CHECK (public.is_conversation_participant(id, auth.uid()));

CREATE POLICY "Users can insert conversations they belong to"
  ON public.conversations FOR INSERT TO authenticated
  WITH CHECK (
    ((auth.uid() = user1_id) OR (auth.uid() = user2_id))
    AND EXISTS (
      SELECT 1
      FROM public.user_connections uc
      WHERE uc.status = 'accepted'::text
        AND (
          (uc.requester_id = conversations.user1_id AND uc.receiver_id = conversations.user2_id)
          OR (uc.requester_id = conversations.user2_id AND uc.receiver_id = conversations.user1_id)
        )
    )
  );

-- 5. Fix messages RLS (fix cp.conversation_id = cp.conversation_id tautologies)
DROP POLICY IF EXISTS "Participants can view messages" ON public.messages;
DROP POLICY IF EXISTS "Participants can insert messages as themselves" ON public.messages;
DROP POLICY IF EXISTS "Participants can update message read receipts" ON public.messages;

CREATE POLICY "Participants can view messages"
  ON public.messages FOR SELECT TO authenticated
  USING (public.is_conversation_participant(conversation_id, auth.uid()));

CREATE POLICY "Participants can insert messages as themselves"
  ON public.messages FOR INSERT TO authenticated
  WITH CHECK (
    sender_id = auth.uid()
    AND public.is_conversation_participant(conversation_id, auth.uid())
    AND EXISTS (
      SELECT 1
      FROM public.conversation_participants cp
      WHERE cp.conversation_id = messages.conversation_id
        AND cp.user_id <> auth.uid()
    )
  );

CREATE POLICY "Participants can update message read receipts"
  ON public.messages FOR UPDATE TO authenticated
  USING (sender_id <> auth.uid() AND public.is_conversation_participant(conversation_id, auth.uid()))
  WITH CHECK (sender_id <> auth.uid() AND public.is_conversation_participant(conversation_id, auth.uid()));

-- 6. Fix message_attachments RLS (fix cp.conversation_id = cp.conversation_id & m.conversation_id = m.conversation_id tautologies)
DROP POLICY IF EXISTS "Participants can view attachments" ON public.message_attachments;
DROP POLICY IF EXISTS "Participants can insert attachments" ON public.message_attachments;

CREATE POLICY "Participants can view attachments"
  ON public.message_attachments FOR SELECT TO authenticated
  USING (public.is_conversation_participant(conversation_id, auth.uid()));

CREATE POLICY "Participants can insert attachments"
  ON public.message_attachments FOR INSERT TO authenticated
  WITH CHECK (
    uploader_id = auth.uid()
    AND public.is_conversation_participant(conversation_id, auth.uid())
    AND EXISTS (
      SELECT 1
      FROM public.messages m
      WHERE m.id = message_attachments.message_id
        AND m.conversation_id = message_attachments.conversation_id
        AND m.sender_id = auth.uid()
    )
  );

-- 7. Tighten remaining public-role policies to authenticated & fix user_connections / event_attendance
DROP POLICY IF EXISTS "Users can view own service records" ON public.community_service_records;
CREATE POLICY "Users can view own service records"
  ON public.community_service_records FOR SELECT TO authenticated
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can view own event attendance" ON public.event_attendance;
CREATE POLICY "Users can view own event attendance"
  ON public.event_attendance FOR SELECT TO authenticated
  USING (auth.uid() = user_id AND verified = true);

DROP POLICY IF EXISTS "Users can view their own group memberships" ON public.group_memberships;
DROP POLICY IF EXISTS "Users can join groups" ON public.group_memberships;
DROP POLICY IF EXISTS "Users can leave groups" ON public.group_memberships;

CREATE POLICY "Users can view their own group memberships"
  ON public.group_memberships FOR SELECT TO authenticated
  USING (auth.uid() = user_id);

CREATE POLICY "Users can join groups"
  ON public.group_memberships FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Users can leave groups"
  ON public.group_memberships FOR DELETE TO authenticated
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can view own connections" ON public.user_connections;
DROP POLICY IF EXISTS "Users can request connections" ON public.user_connections;
DROP POLICY IF EXISTS "Users can update own connections" ON public.user_connections;
DROP POLICY IF EXISTS "Users can delete own connections" ON public.user_connections;

CREATE POLICY "Users can view own connections"
  ON public.user_connections FOR SELECT TO authenticated
  USING (auth.uid() = requester_id OR auth.uid() = receiver_id);

CREATE POLICY "Users can request connections"
  ON public.user_connections FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = requester_id AND status = 'pending'::text);

CREATE POLICY "Users can update own connections"
  ON public.user_connections FOR UPDATE TO authenticated
  USING (auth.uid() = receiver_id AND status = 'pending'::text)
  WITH CHECK (auth.uid() = receiver_id AND status = ANY (ARRAY['accepted'::text, 'declined'::text]));

CREATE POLICY "Users can delete own connections"
  ON public.user_connections FOR DELETE TO authenticated
  USING (auth.uid() = requester_id AND status = 'pending'::text);

DROP POLICY IF EXISTS "Users can view their own goals" ON public.user_goals;
DROP POLICY IF EXISTS "Users can insert their own goals" ON public.user_goals;
DROP POLICY IF EXISTS "Users can update their own goals" ON public.user_goals;
DROP POLICY IF EXISTS "Users can delete their own goals" ON public.user_goals;

CREATE POLICY "Users can view their own goals"
  ON public.user_goals FOR SELECT TO authenticated
  USING (auth.uid() = user_id);

CREATE POLICY "Users can insert their own goals"
  ON public.user_goals FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Users can update their own goals"
  ON public.user_goals FOR UPDATE TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Users can delete their own goals"
  ON public.user_goals FOR DELETE TO authenticated
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can view their own preferences" ON public.user_preferences;
DROP POLICY IF EXISTS "Users can insert their own preferences" ON public.user_preferences;
DROP POLICY IF EXISTS "Users can update their own preferences" ON public.user_preferences;

CREATE POLICY "Users can view their own preferences"
  ON public.user_preferences FOR SELECT TO authenticated
  USING (auth.uid() = user_id);

CREATE POLICY "Users can insert their own preferences"
  ON public.user_preferences FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Users can update their own preferences"
  ON public.user_preferences FOR UPDATE TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can view their own tags" ON public.user_tags;
DROP POLICY IF EXISTS "Users can insert their own tags" ON public.user_tags;
DROP POLICY IF EXISTS "Users can update their own tags" ON public.user_tags;
DROP POLICY IF EXISTS "Users can delete their own tags" ON public.user_tags;

CREATE POLICY "Users can view their own tags"
  ON public.user_tags FOR SELECT TO authenticated
  USING (auth.uid() = user_id);

CREATE POLICY "Users can insert their own tags"
  ON public.user_tags FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Users can update their own tags"
  ON public.user_tags FOR UPDATE TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Users can delete their own tags"
  ON public.user_tags FOR DELETE TO authenticated
  USING (auth.uid() = user_id);
