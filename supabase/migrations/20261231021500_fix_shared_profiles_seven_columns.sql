-- Fix shared_profiles to match hosted's 7 columns (without exposing id)
-- and enforce strict SELECT-only grants for anon and authenticated.

DROP VIEW IF EXISTS public.shared_profiles;

CREATE VIEW public.shared_profiles AS
SELECT
  username,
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

REVOKE ALL ON public.shared_profiles FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.shared_profiles TO anon, authenticated;
