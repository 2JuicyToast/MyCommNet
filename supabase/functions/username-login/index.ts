// Sign in with a username without ever revealing the account's email.
// Deploy with JWT verification off: the caller is not signed in yet.
import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const reply = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });

// Same answer for an unknown username and a wrong password.
const invalid = () => reply({ error: "Invalid login credentials" }, 401);

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply({ error: "Method not allowed" }, 405);

  try {
    const { username, password } = await req.json();
    if (typeof username !== "string" || typeof password !== "string") return invalid();

    const name = username.trim().replace(/^@/, "").toLowerCase();
    if (!/^[a-z0-9._]{3,28}$/.test(name)) return invalid();

    const url = Deno.env.get("SUPABASE_URL")!;
    const options = { auth: { persistSession: false, autoRefreshToken: false } };
    const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, options);

    const { data: profile } = await admin
      .from("profiles")
      .select("id")
      .ilike("username", name.replace(/_/g, "\\_"))
      .maybeSingle();
    if (!profile) return invalid();

    const { data: account } = await admin.auth.admin.getUserById(profile.id);
    const email = account?.user?.email;
    if (!email) return invalid();

    const client = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, options);
    const { data, error } = await client.auth.signInWithPassword({ email, password });
    if (error || !data.session) {
      return error?.status === 429
        ? reply({ error: "Too many attempts. Try again shortly." }, 429)
        : invalid();
    }

    return reply({
      access_token: data.session.access_token,
      refresh_token: data.session.refresh_token,
    });
  } catch {
    return reply({ error: "Sign-in failed" }, 500);
  }
});
