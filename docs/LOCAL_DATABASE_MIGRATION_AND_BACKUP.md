# MyCommNet Local Database Migration & Backup Guide

**Last inspected:** 2026-12-29  
**Supabase project:** MyCommNet (`hcdudyrvrmbqmlpnbxit`, us-east-1)  
**PostgreSQL:** 17.12 (major version 17)

> This document is an inventory and migration runbook, not a database backup. Keep the cloud project intact until a local restore is verified. Never commit database dumps, user data, uploaded files, credentials, password hashes, service-role keys, or production environment files to Git.

## 1. Goal and architecture

The goal is to reproduce MyCommNet's Supabase backend locally with Docker and preserve existing cloud accounts, database records, and uploaded files.

Use the Supabase local/self-hosted stack, not a bare PostgreSQL container. MyCommNet depends on Supabase Auth, the Supabase API, Storage, Row Level Security (RLS), and Realtime. A PostgreSQL-only container does not provide these services.

Docker Desktop runs the containers; the Supabase CLI manages the local stack. The local stack is useful for development and staging. Public production hosting requires a properly operated server/VPS, persistent volumes, TLS/reverse proxy, monitoring, security updates, backups, email delivery, and load testing. Moving away from hosted quotas does not remove infrastructure limits: capacity still depends on CPU, RAM, disk, network, connection pooling, storage, and query efficiency. Avoid allowing cloud and local databases to accept independent writes without a deliberate replication design.

## 2. Existing repository configuration

The repository already contains `supabase/config.toml`. It specifies:
- API port `54321`, PostgreSQL port `54322`, Studio port `54323`.
- PostgreSQL major version `17`, matching the cloud project's major version.
- Auth, Storage, Realtime, Edge Runtime, and local email testing enabled.
- Local site URL `http://127.0.0.1:3000`.
- Seed file `supabase/seed.sql`.

The app's `artifacts/app/src/lib/supabase.ts` reads `VITE_SUPABASE_URL` and `VITE_SUPABASE_PUBLISHABLE_KEY`. The Vite config proxies `/supabase` to `LOCAL_SUPABASE_URL`, defaulting to `http://127.0.0.1:54321`. For local development, point these variables at the local API and local public key. Keep production variables separate. Never expose a service-role/secret key through a `VITE_` variable or browser bundle.

### Outdated migration script

`scripts/migrate-supabase.mjs` is not a faithful migration of the current live database. It describes older profile/preference columns, and it does not transfer Auth accounts, existing rows, or Storage file bytes. **Do not use this script to create or restore the local database.** Reconcile the committed SQL migrations with the live cloud schema instead.

## 3. Live application database inventory

The following was inspected directly in the cloud project on 2026-12-29.

| Public table | Purpose | Rows at inspection |
|---|---|---:|
| `profiles` | User profiles and Community Pass fields | 5 |
| `user_preferences` | Onboarding and personalization | 1 |
| `user_tags` | User tags | 18 |
| `user_goals` | Goals and progress | 2 |
| `community_groups` | Community group definitions | 9 |
| `group_memberships` | User/group membership links | 2 |
| `user_connections` | Connection requests/relationships | 0 |
| `event_attendance` | Attendance and verification | 0 |
| `community_service_records` | Service hours and approvals | 0 |
| `conversations` | Direct/group conversations | 0 |
| `conversation_participants` | Conversation membership/read state | 0 |
| `messages` | Message content and read state | 0 |
| `message_attachments` | Attachment metadata and Storage paths | 0 |

There are 12 application base tables. The sum of the observed row counts is 37. Counts are a dated snapshot, not a permanent value.

### 3.1 Columns and relationships

All UUIDs, timestamps, arrays, JSON/JSONB values, defaults, constraints, and relationships must be preserved. Nullable columns are marked `?`; NOT NULL columns are marked `!`.

**`public.profiles`**
- `id uuid!` — primary key and FK to `auth.users.id`.
- `full_name text?`, `username text?`, `bio text?`, `onboarding_complete boolean?` (default false), `created_at timestamptz?` (default now).
- `avatar_url text?`, `banner_url text?`, `links jsonb!` (default []), `headline text?` (max 120 chars), `pass_intro text?` (max 500 chars).
- `selected_skills text[]!` (default []), `pass_visibility jsonb!` (default intro/headline/skills true and stats false), `updated_at timestamptz!` (default now).

**`public.user_preferences`**
- `user_id uuid!` — primary key and FK to `auth.users.id`.
- `zip_code text?`, `age_range text?`, `life_status text?`, `occupation text?`, `transportation_modes text[]?`, `travel_range text?`, `low_cost_priority boolean?`.
- `access_preferences text[]?`, `resource_interests text[]?`, `personal_interests text[]?`, `career_interests text[]?`, `content_preference text?`, `engagement_preference text?`.
- `onboarding_completed boolean?`, `updated_at timestamptz?`, `created_at timestamptz?`, `gender text?`, `ethnicity text?`.

**`public.user_tags`**
- `id bigint!` — primary key, identity always; `user_id uuid!` — FK to `auth.users.id`.
- `tag text!`, `source text?`, `created_at timestamptz?` (default now).

**`public.user_goals`**
- `id uuid!` — primary key, generated UUID; `user_id uuid!` — FK to `auth.users.id`.
- `goal_key text!`, `title text!`, `description text!`, `action_label text!`, `action_route text?`.
- `status text!` (active/completed; default active), `step text!` (discover/confirm/completed; default discover).
- `created_at timestamptz!`, `updated_at timestamptz!`, `completed_at timestamptz?`.
- `goal_type text!` (personal/career/learning/community/wellbeing/other; default personal), `completion_requirement text!` (default empty), `target_date date?`, `completion_context text!` (self/mycommnet/mycommnet_supported/in_app; default self).

**`public.community_groups`**
- `id uuid!` — primary key, generated UUID; `slug text!` unique; `name text!`.
- `description text!` (default empty), `category text!` (default Community), `is_active boolean!` (default true), `created_at timestamptz!` (default now).

**`public.group_memberships`**
- `id uuid!` — primary key, generated UUID; `group_id uuid!` — FK to `community_groups.id`; `user_id uuid!` — FK to `auth.users.id`; `joined_at timestamptz!` (default now).

**`public.user_connections`**
- `id uuid!` — primary key, generated UUID; `requester_id uuid!` and `receiver_id uuid!` — FKs to `auth.users.id`.
- `status text!` (pending/accepted/declined; default pending), `created_at timestamptz!`, `updated_at timestamptz!` (default now).

**`public.event_attendance`**
- `id uuid!` — primary key, generated UUID; `user_id uuid!` — FK to `auth.users.id`; `event_name text!`; `attended_at timestamptz!` (default now).
- `verified boolean!` (default false), `verified_at timestamptz?`, `verified_by uuid?` (FK to `auth.users.id`), `created_at timestamptz!` (default now).

**`public.community_service_records`**
- `id uuid!` — primary key, generated UUID; `user_id uuid!` — FK to `auth.users.id`.
- `organization_name text!`, `hours numeric!` (must be > 0), `service_date date!` (default current date).
- `status text!` (pending/approved/rejected; default pending), `approved_at timestamptz?`, `approved_by uuid?` (FK to `auth.users.id`), `created_at timestamptz!` (default now).

**`public.conversations`**
- `id uuid!` — primary key, generated UUID; `type text!` (direct/group; default direct).
- `user1_id uuid!` and `user2_id uuid!` — FKs to `auth.users.id`; `created_at timestamptz!`, `updated_at timestamptz!` (default now).

**`public.conversation_participants`**
- `id uuid!` — primary key, generated UUID; `conversation_id uuid!` — FK to `conversations.id`; `user_id uuid!` — FK to `auth.users.id`.
- `last_read_at timestamptz!`, `created_at timestamptz!` (default now).

**`public.messages`**
- `id uuid!` — primary key, generated UUID; `conversation_id uuid!` — FK to `conversations.id`; `sender_id uuid!` — FK to `auth.users.id`.
- `body text!` (default empty; max 10,000 chars), `is_read boolean!` (default false), `read_at timestamptz?`, `created_at timestamptz!` (default now).

**`public.message_attachments`**
- `id uuid!` — primary key, generated UUID; `message_id uuid!` — FK to `messages.id`; `conversation_id uuid!` — FK to `conversations.id`; `uploader_id uuid!` — FK to `auth.users.id`.
- `file_name text!`, `file_size integer!` (1 byte to 10 MiB), `file_type text!`, `storage_path text!` unique, `created_at timestamptz!` (default now).

### 3.2 View

`public.shared_profiles` is a view, not a base table. It exposes selected Community Pass profile fields. Recreate its exact SQL definition and security behavior; do not copy it as a separate table of rows.

## 4. Auth accounts and identities

Cloud currently has **5 Auth users and 5 Auth identity records**. Profile IDs refer to the same user UUIDs. Preserve those UUIDs so existing profile, tag, goal, membership, and future relationship records still refer to the correct people.

Auth is managed by Supabase. Do not manually invent an Auth schema or assume copying `public.profiles` preserves login accounts. The migration must account for:
- Auth user UUIDs, email/phone, confirmation state, provider identities, and relevant metadata.
- Password hashes, using a supported Supabase Auth migration procedure so existing credentials can be retained where supported.
- Auth settings, redirect URLs, and configured OAuth/email providers.
- Users may need to sign in again after cutover. Do not copy active sessions/refresh tokens as a shortcut.
- Never place raw hashes, tokens, recovery codes, or user PII in this document or Git.

## 5. Storage buckets and files

Cloud currently has three buckets and seven objects:

| Bucket | Public? | Maximum file size | Objects |
|---|---:|---:|---:|
| `avatars` | Yes | 2 MiB | 6 |
| `banners` | Yes | 4 MiB | 1 |
| `message-attachments` | No | 10 MiB | 0 |

Back up both bucket/object metadata and the actual binary file bytes. Copy the six avatar files and one banner file while retaining their exact object paths, because profile URLs and attachment records may depend on them. Keep `message-attachments` private. Copying `storage.objects` rows alone does not copy the files.

## 6. Other database behavior to preserve

- **RLS:** enabled on public application tables. Preserve policies, roles, grants, and predicates—not just table structures. Policies cover profile visibility, owner data, memberships, connections, attendance, service records, and private messaging.
- **Public functions observed:** `get_group_member_counts()`, `get_or_create_direct_conversation(uuid)`, `guard_conversation_updates()`, `guard_message_updates()`, `handle_new_user()`, `is_conversation_participant(uuid, uuid)`, `prevent_profile_stat_edits()`, `set_profiles_updated_at()`. Preserve exact definitions, grants, and security modes. Review SECURITY DEFINER functions' search_path and authorization checks.
- **Triggers:** preserve signup profile creation, conversation/message guards, profile-stat protection, and profile updated-at behavior.
- **Realtime:** the app subscribes to message/conversation changes. Preserve publication membership and verify subscriptions locally.
- **Installed extensions observed:** `pgcrypto`, `uuid-ossp`, `supabase_vault`, and `pg_stat_statements`. Other extensions may be available but not installed; do not enable every available extension indiscriminately.
- **Migration history:** cloud reports 10 migration versions dated 2026-10-26 and 2026-10-27. Compare each cloud version with the repository's `supabase/migrations/` files before applying migrations.

## 7. Recommended migration sequence

### Phase A — Protect cloud
1. Keep the cloud project running and canonical.
2. Pause schema changes during the final export or arrange a short write freeze.
3. Record schema, migration versions, row counts, policies, functions/triggers, extensions, Storage bucket settings, and object inventory.
4. Create an encrypted backup outside Git before attempting a restore.

### Phase B — Start local Supabase
1. Start Docker Desktop.
2. Check the installed CLI using `supabase --version`; use `supabase --help` and `supabase db --help` to confirm exact command syntax for that version.
3. Use the existing `supabase/config.toml` (Postgres major version 17).
4. Reconcile committed SQL migrations against cloud migration history.
5. From the repository root, run `supabase start`.
6. Apply the reconciled migrations, then verify tables, view, keys, constraints, RLS, functions, triggers, extensions, and Realtime.
7. Do not run the outdated `scripts/migrate-supabase.mjs`.

### Phase C — Export cloud
1. Use the current supported Supabase CLI/PostgreSQL backup workflow against the remote database connection. Keep schema and data exports separate and encrypted.
2. Export all required `public` data. Migrate Auth users/identities using the documented Supabase Auth procedure; do not blindly copy every internal Auth table.
3. Use a consistent snapshot or write freeze so related records agree.
4. Export Storage file bytes separately and verify each file; retain original object paths.
5. Store exports outside Git. Do not commit production `.env` files or database URLs containing passwords.

### Phase D — Restore local
1. Restore schema and migrations first.
2. Restore Auth accounts and identity records with original user UUIDs.
3. Restore application rows, preserving primary keys, UUIDs, timestamps, arrays, JSONB values, and relationships. Restore parent rows before dependent rows.
4. Recreate bucket configuration and upload the seven objects to their original paths.
5. Verify RLS, grants, functions, triggers, and Realtime publication membership.
6. Point only the local development environment at the local API URL and local public key. Keep production environment values separate.

### Phase E — Verify before cutover
Compare cloud and local:
- Exact row counts for each public table, Auth users, and Auth identities.
- User UUIDs and profile-to-Auth references.
- Primary keys, foreign keys, uniqueness and check constraints.
- All three buckets, privacy settings, seven objects, original paths, and file checksums.
- RLS policies, functions, triggers, grants, extensions, and Realtime publication tables.
- Sign-up, sign-in, sign-out, password reset, onboarding, profile edits, groups, memberships, connections, messaging, and file upload/download.
- A separate tested backup of the restored local instance.

Do not switch real users until restore verification passes and the self-hosted service is reachable over a secure public endpoint with a rollback plan.

## 8. Snapshot summary

| Item | Count |
|---|---:|
| Auth users | 5 |
| Auth identities | 5 |
| Public application tables | 12 |
| Public application rows (sum) | 37 |
| Storage buckets | 3 |
| Storage objects | 7 |
| Public functions | 8 |
| Cloud migration history entries | 10 |
| PostgreSQL major version | 17 |

The 37 public rows are profiles 5 + preferences 1 + tags 18 + goals 2 + groups 9 + memberships 2. The remaining listed public tables currently have zero rows.

## 9. Not yet completed

This document does not contain:
- A full schema dump or data dump.
- A tested local restore of the five Auth accounts.
- A binary export/restore of the seven Storage objects.
- A complete cloud-versus-repository migration comparison.
- A verified local end-to-end test or production deployment.

This file is the map and checklist. The actual backup files must be generated, encrypted, and stored separately from the repository.
