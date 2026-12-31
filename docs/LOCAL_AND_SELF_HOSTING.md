# MyCommNet — Local Supabase & Self-Hosting Guide

## 1. Local Environment Overview
- **API URL**: `http://127.0.0.1:54321`
- **Postgres**: `127.0.0.1:54322` (`postgres` database)
- **Studio**: `http://127.0.0.1:54323`
- **Mailpit**: `http://127.0.0.1:54324`
- **Stack requirements**: Docker Desktop, Supabase CLI (`3.8.0`), Node.js, `pnpm`.
- **Auth config (`supabase/config.toml`)**:
  - `auth.email.enabled = true`, `auth.email.enable_confirmations = false` (matches hosted "Confirm email" OFF; do not treat unconfirmed emails as verified).
  - `auth.sms.enabled = false`.
  - Deprecated `enable_signup` keys were replaced with `enabled` for Supabase CLI v4 compatibility.

## 2. Environment Variables (Local vs. Production)
Defined in `artifacts/app/.env.example` (never commit `.env` files, dumps, or keys):

| Variable | Local | Production |
| --- | --- | --- |
| `VITE_SUPABASE_URL` | `http://127.0.0.1:54321` | Hosted project URL (or self-hosted Kong URL) |
| `VITE_SUPABASE_PUBLISHABLE_KEY` | Local anon/publishable key from `supabase status` | Hosted/self-hosted publishable key |
| `VITE_GEOAPIFY_API_KEY` | Dev key | Prod key |
| `VITE_MAP_DEFAULT_LAT` / `VITE_MAP_DEFAULT_LNG` | Optional | Optional |

Never place `SERVICE_ROLE_KEY` or secret keys in frontend code or `VITE_*` variables.

## 3. Migration History & Reproducibility
All 18 ordered SQL migrations live in `supabase/migrations/`:
1. `20260702000000_initial_schema.sql` through `20261026210000_community_groups_and_memberships.sql` — baseline app schema.
2. `20261230223506` through `20261231014223` — local alignment migrations (preferences, tags, activity/connection columns, core constraints, function permissions, triggers).
3. `20261231020000_fix_rls_security_and_grants.sql` — fixes RLS policies, removes direct `conversation_participants` INSERT policy, fixes messaging tautologies, revokes `anon` access to `public.profiles`, scopes policies to `authenticated`.
4. `20261231021500_fix_shared_profiles_seven_columns.sql` — keeps `public.shared_profiles` at hosted's 7 columns (no `id`), `REVOKE ALL` from `PUBLIC, anon, authenticated`, `GRANT SELECT` only to `anon, authenticated`.
5. `20261231023000_align_functions_realtime_and_storage.sql` — aligns `get_group_member_counts()`, `get_or_create_direct_conversation(uuid)`, `handle_new_user()`, `supabase_realtime` (`public.messages` only), storage bucket limits, and `storage.objects` RLS policies.

All 18 migrations were verified to apply cleanly on a disposable database (`13` public tables, `8` public functions).

### Deploying Security Fixes to Hosted Production
1. **Deploy frontend first**: `artifacts/app/src/routes/login.tsx` and `artifacts/app/src/routes/share.$username.tsx`.
   - `login.tsx` now checks username availability via `shared_profiles.select("username")` instead of `profiles.select("id")`.
   - `share.$username.tsx` keeps the 7-column view query for `anon` and resolves `id` from `profiles` only for `authenticated` users.
   - *Breakage if reversed*: Applying the SQL before deploying `login.tsx` causes logged-out username availability checks on signup to fail and falsely appear available until the frontend deploys.
2. **Apply `production_security_fixes.sql` manually** (stored outside the repo in `MyCommNet-Backups\Antigravity-Working\production_security_fixes.sql`).
3. **Reconcile migration history without re-running SQL**: do **not** run `supabase db push` for those fixes; record them with `supabase migration repair --status applied <versions> --remote` only after verifying hosted matches each migration.

## 4. Storage Buckets & Policies
| Bucket | Public | Size Limit | Purpose |
| --- | --- | --- | --- |
| `avatars` | Yes | 2 MiB (`2097152`) | User profile avatars (`{user_id}/*`) |
| `banners` | Yes | 4 MiB (`4194304`) | User profile banners (`{user_id}/*`) |
| `message-attachments` | No | 10 MiB (`10485760`) | Private attachments (`{conversation_id}/*`) |

10 RLS policies on `storage.objects` restrict avatar/banner writes to the owning `auth.uid()` folder and restrict `message-attachments` reads/writes/deletes to conversation participants via `is_conversation_participant()`.

## 5. Backup & Restoration Procedure
- **Public data**: `supabase db dump --remote --data-only -s public -f fresh_public_data.sql`
- **Auth & storage metadata (no sessions/tokens)**:
  `supabase db dump --remote --data-only -s auth,storage -x auth.sessions,auth.refresh_tokens,auth.mfa_amr_claims,auth.flow_state,auth.one_time_tokens,auth.audit_log_entries,auth.saml_relay_states,auth.sso_sessions,auth.mfa_factors,auth.mfa_challenges,storage.migrations,storage.s3_multipart_uploads,storage.s3_multipart_uploads_parts -f fresh_auth_storage_data.sql`
- **Storage objects**: `supabase storage --experimental cp -r ss:///avatars . --remote` and `ss:///banners`
- **Local restore**: Restore SQL inside a transaction with `SET LOCAL session_replication_role = 'replica'`, excluding `storage.buckets`/`storage.objects` if uploading files via `supabase storage --experimental cp -r ... ss:///`. Always store dumps outside the Git repository.

## 6. Future Self-Hosting Dependencies
To move off hosted Supabase to your own server, configure the open-source Supabase Docker stack (or equivalent services):
- **PostgreSQL 17** with extensions `pgcrypto` and `pg_stat_statements`.
- **GoTrue (Supabase Auth)** configured with SMTP, JWT secret, `SITE_URL`, and `ENABLE_EMAIL_AUTOCONFIRM=true` (matching `enable_confirmations = false`).
- **PostgREST** exposing the `public` schema with `anon` and `authenticated` roles.
- **Realtime** subscribed to `supabase_realtime` publication (`public.messages`).
- **Storage API** backed by local filesystem or S3-compatible object storage (e.g., MinIO/R2) for `avatars`, `banners`, and `message-attachments`.
- **Kong / Reverse Proxy** terminating TLS and routing `/auth/v1`, `/rest/v1`, `/realtime/v1`, and `/storage/v1`.
