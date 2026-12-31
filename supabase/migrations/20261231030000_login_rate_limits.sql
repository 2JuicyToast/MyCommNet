-- Corrected migration for persistent username-login rate limiting.

CREATE TABLE IF NOT EXISTS public.login_rate_limits (
  bucket_key text PRIMARY KEY CHECK (btrim(bucket_key) <> '' AND length(bucket_key) <= 200),
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
  lockout_count integer NOT NULL DEFAULT 0 CHECK (lockout_count >= 0),
  window_started_at timestamptz NOT NULL DEFAULT now(),
  locked_until timestamptz,
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_login_rate_limits_updated_at
  ON public.login_rate_limits (updated_at);

ALTER TABLE public.login_rate_limits ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.login_rate_limits FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.login_rate_limits TO service_role;

CREATE OR REPLACE FUNCTION public.check_and_increment_login_rate_limit(
  p_bucket_key text,
  p_max_attempts integer DEFAULT 10,
  p_window_seconds integer DEFAULT 900,
  p_lockout_seconds integer DEFAULT 900
)
RETURNS TABLE(allowed boolean, retry_after_seconds integer)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_now timestamptz := now();
  v_row public.login_rate_limits%ROWTYPE;
  v_next_lockout_count integer;
  v_effective_lockout_seconds integer;
BEGIN
  IF p_bucket_key IS NULL OR btrim(p_bucket_key) = '' OR length(p_bucket_key) > 200 THEN
    RAISE EXCEPTION 'Invalid bucket_key' USING ERRCODE = '22023';
  END IF;
  IF p_max_attempts IS NULL OR p_max_attempts < 1 THEN
    RAISE EXCEPTION 'p_max_attempts must be >= 1' USING ERRCODE = '22023';
  END IF;
  IF p_window_seconds IS NULL OR p_window_seconds < 1 THEN
    RAISE EXCEPTION 'p_window_seconds must be >= 1' USING ERRCODE = '22023';
  END IF;
  IF p_lockout_seconds IS NULL OR p_lockout_seconds < 1 OR p_lockout_seconds > 86400 THEN
    RAISE EXCEPTION 'p_lockout_seconds must be between 1 and 86400' USING ERRCODE = '22023';
  END IF;

  -- Concurrency-safe initialization: ensure row exists before acquiring row lock.
  INSERT INTO public.login_rate_limits (bucket_key, attempts, lockout_count, window_started_at, locked_until, updated_at)
  VALUES (p_bucket_key, 0, 0, v_now, NULL, v_now)
  ON CONFLICT (bucket_key) DO NOTHING;

  SELECT * INTO v_row
  FROM public.login_rate_limits
  WHERE bucket_key = p_bucket_key
  FOR UPDATE;

  -- Active lockout: reject without incrementing further.
  IF v_row.locked_until IS NOT NULL AND v_row.locked_until > v_now THEN
    RETURN QUERY SELECT false, GREATEST(1, CEIL(EXTRACT(EPOCH FROM (v_row.locked_until - v_now)))::integer);
    RETURN;
  END IF;

  -- Expired lockout: reset attempts and window cleanly, keeping lockout_count for progressive throttling.
  IF v_row.locked_until IS NOT NULL AND v_row.locked_until <= v_now THEN
    UPDATE public.login_rate_limits
    SET attempts = 1,
        window_started_at = v_now,
        locked_until = NULL,
        updated_at = v_now
    WHERE bucket_key = p_bucket_key;
    RETURN QUERY SELECT true, 0;
    RETURN;
  END IF;

  -- Expired window (no active lockout): reset window, attempts, and lockout escalation.
  IF v_row.window_started_at + make_interval(secs => p_window_seconds) <= v_now THEN
    UPDATE public.login_rate_limits
    SET attempts = 1,
        lockout_count = 0,
        window_started_at = v_now,
        locked_until = NULL,
        updated_at = v_now
    WHERE bucket_key = p_bucket_key;
    RETURN QUERY SELECT true, 0;
    RETURN;
  END IF;

  -- Exceeded allowed attempts in current window: apply progressive lockout (1x, 2x, 4x capped at 1 hour).
  IF v_row.attempts + 1 > p_max_attempts THEN
    v_next_lockout_count := v_row.lockout_count + 1;
    v_effective_lockout_seconds := LEAST(
      3600,
      p_lockout_seconds * (2 ^ LEAST(v_next_lockout_count - 1, 2))::integer
    );

    UPDATE public.login_rate_limits
    SET attempts = v_row.attempts + 1,
        lockout_count = v_next_lockout_count,
        locked_until = v_now + make_interval(secs => v_effective_lockout_seconds),
        updated_at = v_now
    WHERE bucket_key = p_bucket_key;

    RETURN QUERY SELECT false, v_effective_lockout_seconds;
    RETURN;
  END IF;

  -- Allowed attempt within current window.
  UPDATE public.login_rate_limits
  SET attempts = v_row.attempts + 1,
      updated_at = v_now
  WHERE bucket_key = p_bucket_key;

  RETURN QUERY SELECT true, 0;
END;
$function$;

CREATE OR REPLACE FUNCTION public.reset_login_rate_limit(p_bucket_key text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF p_bucket_key IS NULL OR btrim(p_bucket_key) = '' OR length(p_bucket_key) > 200 THEN
    RAISE EXCEPTION 'Invalid bucket_key' USING ERRCODE = '22023';
  END IF;

  DELETE FROM public.login_rate_limits WHERE bucket_key = p_bucket_key;
END;
$function$;

-- Dedicated batched cleanup function (call from pg_cron or scheduled task, not per login).
CREATE OR REPLACE FUNCTION public.prune_login_rate_limits(
  p_older_than_seconds integer DEFAULT 86400,
  p_batch_size integer DEFAULT 500
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_deleted integer := 0;
BEGIN
  IF p_older_than_seconds IS NULL OR p_older_than_seconds < 60 THEN
    RAISE EXCEPTION 'p_older_than_seconds must be >= 60' USING ERRCODE = '22023';
  END IF;
  IF p_batch_size IS NULL OR p_batch_size < 1 OR p_batch_size > 10000 THEN
    RAISE EXCEPTION 'p_batch_size must be between 1 and 10000' USING ERRCODE = '22023';
  END IF;

  WITH stale AS (
    SELECT bucket_key
    FROM public.login_rate_limits
    WHERE updated_at < now() - make_interval(secs => p_older_than_seconds)
      AND (locked_until IS NULL OR locked_until < now())
    ORDER BY updated_at ASC
    LIMIT p_batch_size
  )
  DELETE FROM public.login_rate_limits l
  USING stale
  WHERE l.bucket_key = stale.bucket_key;

  GET DIAGNOSTICS v_deleted = ROW_COUNT;
  RETURN v_deleted;
END;
$function$;

REVOKE ALL ON FUNCTION public.check_and_increment_login_rate_limit(text, integer, integer, integer)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.check_and_increment_login_rate_limit(text, integer, integer, integer)
  TO service_role;

REVOKE ALL ON FUNCTION public.reset_login_rate_limit(text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reset_login_rate_limit(text)
  TO service_role;

REVOKE ALL ON FUNCTION public.prune_login_rate_limits(integer, integer)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.prune_login_rate_limits(integer, integer)
  TO service_role;
