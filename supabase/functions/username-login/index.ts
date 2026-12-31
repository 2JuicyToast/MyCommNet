// Sign in with a username without ever revealing the account's email.
// Configured with verify_jwt = false in supabase/config.toml (caller is signed out).
import { createClient } from "npm:@supabase/supabase-js@2";

const MAX_BODY_BYTES = 4096;
const MAX_PASSWORD_LENGTH = 256;
const MIN_HMAC_SECRET_LENGTH = 32;

// Dual-bucket strategy (avoids global username lockout from unrelated IPs):
// - Per-IP bucket: caps total username-login attempts from a single IP.
// - Per-(IP + username) bucket: stricter progressive lockout per caller/account pair.
const IP_MAX_ATTEMPTS = 25;
const IP_WINDOW_SECONDS = 900; // 15 minutes
const IP_BASE_LOCKOUT_SECONDS = 300; // 5m -> 10m -> 20m (capped at 1h in SQL)

const IP_USER_MAX_ATTEMPTS = 5;
const IP_USER_WINDOW_SECONDS = 900; // 15 minutes
const IP_USER_BASE_LOCKOUT_SECONDS = 60; // 1m -> 2m -> 4m (capped at 1h in SQL)

const DEFAULT_DEV_ORIGINS = [
  "http://localhost:5173",
  "http://127.0.0.1:5173",
  "http://localhost:3000",
  "http://127.0.0.1:3000",
];

function getAllowedOrigins(): Set<string> {
  const configured = (Deno.env.get("ALLOWED_ORIGINS") ?? "")
    .split(",")
    .map((o) => o.trim())
    .filter(Boolean);
  return new Set([...configured, ...DEFAULT_DEV_ORIGINS]);
}

function corsHeaders(req: Request): Record<string, string> {
  const origin = req.headers.get("origin");
  const allowed = getAllowedOrigins();
  const headers: Record<string, string> = {
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
  if (origin && allowed.has(origin)) {
    headers["Access-Control-Allow-Origin"] = origin;
  }
  return headers;
}

const reply = (req: Request, body: unknown, status = 200, extraHeaders?: Record<string, string>) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders(req), "Content-Type": "application/json", ...extraHeaders },
  });

// Same answer for an unknown username, invalid format, and wrong password.
const invalid = (req: Request) => reply(req, { error: "Invalid login credentials" }, 401);

const rateLimited = (req: Request, retryAfterSeconds: number) =>
  reply(
    req,
    { error: "Too many attempts. Try again shortly." },
    429,
    { "Retry-After": String(Math.max(1, retryAfterSeconds)) },
  );

// Reads client IP from trusted proxy headers only:
// 1. Hosted Supabase (Cloudflare): always prefers `cf-connecting-ip`.
// 2. Self-hosted / local behind a verified single reverse proxy: only falls back
//    to the rightmost `x-forwarded-for` entry when TRUST_X_FORWARDED_FOR="true"
//    is explicitly set (ensure that proxy overwrites client-supplied headers).
// Returns null if no trustworthy client IP is available (never shares "unknown").
function getClientIp(req: Request): string | null {
  const cfIp = req.headers.get("cf-connecting-ip")?.trim();
  if (cfIp) return cfIp;

  if ((Deno.env.get("TRUST_X_FORWARDED_FOR") ?? "").toLowerCase() === "true") {
    const forwarded = req.headers.get("x-forwarded-for");
    if (forwarded) {
      const parts = forwarded.split(",").map((s) => s.trim()).filter(Boolean);
      if (parts.length > 0) return parts[parts.length - 1];
    }
  }

  return null;
}

let cachedHmacKey: { secret: string; key: CryptoKey } | null = null;

async function getHmacKey(): Promise<CryptoKey | null> {
  const secret = Deno.env.get("RATE_LIMIT_HMAC_SECRET") ?? "";
  if (secret.length < MIN_HMAC_SECRET_LENGTH) return null;
  if (cachedHmacKey && cachedHmacKey.secret === secret) return cachedHmacKey.key;

  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  cachedHmacKey = { secret, key };
  return key;
}

async function hmacHex(key: CryptoKey, value: string): Promise<string> {
  const sig = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(value));
  return Array.from(new Uint8Array(sig))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

async function readBoundedJson(req: Request): Promise<Record<string, unknown> | null> {
  const contentLength = Number(req.headers.get("content-length") ?? "0");
  if (Number.isFinite(contentLength) && contentLength > MAX_BODY_BYTES) {
    return null;
  }

  const reader = req.body?.getReader();
  if (!reader) return null;

  const chunks: Uint8Array[] = [];
  let total = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.byteLength;
    if (total > MAX_BODY_BYTES) {
      await reader.cancel();
      return null;
    }
    chunks.push(value);
  }

  const merged = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    merged.set(chunk, offset);
    offset += chunk.byteLength;
  }

  const parsed = JSON.parse(new TextDecoder().decode(merged));
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return null;
  return parsed as Record<string, unknown>;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders(req) });
  if (req.method !== "POST") return reply(req, { error: "Method not allowed" }, 405);

  const origin = req.headers.get("origin");
  if (origin && !getAllowedOrigins().has(origin)) {
    return reply(req, { error: "Origin not allowed" }, 403);
  }

  try {
    const hmacKey = await getHmacKey();
    if (!hmacKey) {
      // Fail closed if RATE_LIMIT_HMAC_SECRET is missing or too short.
      return reply(req, { error: "Sign-in unavailable" }, 503);
    }

    const body = await readBoundedJson(req);
    if (!body) return reply(req, { error: "Invalid request" }, 400);

    const { username, password } = body;
    if (typeof username !== "string" || typeof password !== "string") return invalid(req);
    if (password.length === 0 || password.length > MAX_PASSWORD_LENGTH) return invalid(req);

    const name = username.trim().replace(/^@/, "").toLowerCase();
    if (!/^[a-z0-9._]{3,28}$/.test(name)) return invalid(req);

    const url = Deno.env.get("SUPABASE_URL")!;
    const options = { auth: { persistSession: false, autoRefreshToken: false } };
    const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, options);

    const clientIp = getClientIp(req);
    if (!clientIp) {
      // Fail closed rather than placing all users into a shared "unknown" bucket.
      return reply(req, { error: "Sign-in unavailable" }, 503);
    }
    const ipBucket = `ip:${await hmacHex(hmacKey, clientIp)}`;
    const ipUserBucket = `ipu:${await hmacHex(hmacKey, `${clientIp}:${name}`)}`;

    // 1. Per-IP limit
    const { data: ipLimit, error: ipLimitErr } = await admin.rpc(
      "check_and_increment_login_rate_limit",
      {
        p_bucket_key: ipBucket,
        p_max_attempts: IP_MAX_ATTEMPTS,
        p_window_seconds: IP_WINDOW_SECONDS,
        p_lockout_seconds: IP_BASE_LOCKOUT_SECONDS,
      },
    );
    if (ipLimitErr || !Array.isArray(ipLimit) || !ipLimit[0]) {
      return reply(req, { error: "Sign-in unavailable" }, 503);
    }
    if (!ipLimit[0].allowed) {
      return rateLimited(req, ipLimit[0].retry_after_seconds ?? IP_BASE_LOCKOUT_SECONDS);
    }

    // 2. Per-(IP + username) limit (prevents global username lockout from other IPs)
    const { data: ipUserLimit, error: ipUserLimitErr } = await admin.rpc(
      "check_and_increment_login_rate_limit",
      {
        p_bucket_key: ipUserBucket,
        p_max_attempts: IP_USER_MAX_ATTEMPTS,
        p_window_seconds: IP_USER_WINDOW_SECONDS,
        p_lockout_seconds: IP_USER_BASE_LOCKOUT_SECONDS,
      },
    );
    if (ipUserLimitErr || !Array.isArray(ipUserLimit) || !ipUserLimit[0]) {
      return reply(req, { error: "Sign-in unavailable" }, 503);
    }
    if (!ipUserLimit[0].allowed) {
      return rateLimited(req, ipUserLimit[0].retry_after_seconds ?? IP_USER_BASE_LOCKOUT_SECONDS);
    }

    const { data: profile } = await admin
      .from("profiles")
      .select("id")
      .ilike("username", name.replace(/_/g, "\\_"))
      .maybeSingle();
    if (!profile) return invalid(req);

    const { data: account } = await admin.auth.admin.getUserById(profile.id);
    const email = account?.user?.email;
    if (!email) return invalid(req);

    const client = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, options);
    const { data, error } = await client.auth.signInWithPassword({ email, password });
    if (error || !data.session) {
      return error?.status === 429
        ? rateLimited(req, 60)
        : invalid(req);
    }

    // Clear only the (IP + username) bucket after a successful login.
    await admin.rpc("reset_login_rate_limit", { p_bucket_key: ipUserBucket });

    return reply(req, {
      access_token: data.session.access_token,
      refresh_token: data.session.refresh_token,
    });
  } catch {
    return reply(req, { error: "Sign-in failed" }, 500);
  }
});
