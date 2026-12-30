# Local Database & Docker Setup Guide

This document describes MyCommNet's database schema and how to run a free, local Supabase stack in Docker for development and testing.

> **Important:**
> - A local Docker database is for **local development and testing only**. Public visitors on GitHub Pages cannot reach your local machine; production deployments require a hosted Supabase project and GitHub Actions secrets (`VITE_SUPABASE_URL`, `VITE_SUPABASE_PUBLISHABLE_KEY`, `VITE_GEOAPIFY_API_KEY`).
> - **Never commit** `.env` files, real API keys, or exported `auth.users` / private user data to GitHub.

---

## 1. Local Docker Setup (Windows PowerShell)

### Prerequisites
- **Docker Desktop** (running)
- **Node.js** (v20/v22+) and **Git for Windows**

### First-Time Setup
Open **PowerShell** in your user directory (e.g. `C:\Users\<you>`, **not** `C:\Windows\System32`):

```powershell
# 1. Clone and enter the repository
cd $HOME
git clone https://github.com/2JuicyToast/MyCommNet.git
cd MyCommNet

# 2. Install pnpm and workspace dependencies
#    (Git for Windows provides sh.exe needed by the root preinstall script)
npm install -g --allow-scripts=pnpm pnpm
$env:PATH = "C:\Program Files\Git\bin;$env:PATH"
pnpm install --frozen-lockfile

# 3. Start local Supabase in Docker
#    (Pinned to v2.122.1 to match [inbucket] in supabase/config.toml)
npx -y supabase@2.122.1 start

# 4. Create gitignored artifacts/app/.env (replace <YOUR_GEOAPIFY_KEY>)
@"
VITE_SUPABASE_URL=http://localhost:3000/supabase
VITE_SUPABASE_PUBLISHABLE_KEY=sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH
VITE_GEOAPIFY_API_KEY=<YOUR_GEOAPIFY_KEY>
"@ | Set-Content -Path "artifacts/app/.env" -Encoding UTF8

# 5. Start the Vite dev server on http://localhost:3000
pnpm --filter @workspace/app dev
```

Open **`http://localhost:3000/login`** in your browser.

### macOS / Linux Setup
```bash
git clone https://github.com/2JuicyToast/MyCommNet.git
cd MyCommNet
pnpm install --frozen-lockfile
npx -y supabase@2.122.1 start
```
Create `artifacts/app/.env` with the same 3 `VITE_*` variables above, then run:
```bash
pnpm --filter @workspace/app dev
```

### Common Docker / Supabase Commands
```powershell
# Stop containers (keeps your local database data in Docker volumes)
npx -y supabase@2.122.1 stop

# Stop containers AND delete local database volumes
npx -y supabase@2.122.1 stop --no-backup

# Re-run all migrations from scratch (wipes local data)
npx -y supabase@2.122.1 db reset

# Check running status & local keys
npx -y supabase@2.122.1 status
```

---

## 2. Local Services, Ports & Keys

Docker groups all containers and volumes under **`mycommnet-database`** (`project_id` in `supabase/config.toml`).

| Service | Local URL / Address | Notes |
|---|---|---|
| **Web App (Vite)** | `http://localhost:3000` | Proxies `/supabase/*` to `127.0.0.1:54321` (HTTP + WebSockets) via `artifacts/app/vite.config.ts` |
| **Supabase API / REST / Auth** | `http://127.0.0.1:54321` | REST: `/rest/v1`, GraphQL: `/graphql/v1`, Edge Functions: `/functions/v1` |
| **PostgreSQL** | `postgresql://postgres:postgres@127.0.0.1:54322/postgres` | Direct DB connection |
| **Supabase Studio** | `http://127.0.0.1:54323` | Local DB table editor, SQL editor, auth users, storage browser |
| **Mailpit (Inbucket)** | `http://127.0.0.1:54324` | Captures all local signup / password-reset emails |
| **Storage (S3)** | `http://127.0.0.1:54321/storage/v1/s3` | Region: `local` |

### Default Local Dev Keys
Local Supabase uses standard shared development keys (do **not** use these in production):
- **Publishable Key:** `sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH`
- **Secret (Service Role) & Storage S3 Keys:** Run `npx -y supabase@2.122.1 status` to print them locally.

> **Running multiple websites locally:** If you have another project using local Supabase, keep its `project_id` different in `supabase/config.toml` and either `stop` one project before starting the other, or assign different ports in `supabase/config.toml`.

---

## 3. Database Schema Overview

Migrations live in `supabase/migrations/` and run automatically on `supabase start` or `supabase db reset`.

### `public` Tables & Views

| Table / View | Purpose | Key Columns |
|---|---|---|
| `profiles` | Member profile & Community Pass fields | `id` (PK → `auth.users`), `full_name`, `username`, `bio`, `avatar_url`, `banner_url`, `links` (`jsonb`), `headline`, `pass_intro`, `selected_skills` (`text[]`), `pass_visibility` (`jsonb`), `onboarding_complete` |
| `shared_profiles` *(view)* | Publicly shareable profile fields | `username`, `full_name`, `bio`, `avatar_url`, `headline`, `pass_intro`, `skills` |
| `user_preferences` | Onboarding answers & interests | `user_id` (PK → `auth.users`), `zip_code`, `age_range`, `life_status`, `occupation`, `transportation_modes`, `travel_range`, `low_cost_priority`, `access_preferences`, `resource_interests`, `personal_interests`, `career_interests`, `content_preference`, `engagement_preference`, `onboarding_completed`, `gender`, `ethnicity` |
| `user_tags` | User interest/onboarding tags | `id`, `user_id`, `tag`, `source` |
| `user_goals` | Personal & community goals | `id`, `user_id`, `goal_key`, `title`, `description`, `action_label`, `action_route`, `status` (`active` \| `completed`), `step` (`discover` \| `confirm` \| `completed`), `goal_type`, `completion_requirement`, `target_date`, `completion_context` |
| `user_connections` | Member connection requests | `id`, `requester_id`, `receiver_id`, `status` (`pending` \| `accepted` \| `declined`) |
| `community_groups` | Community groups catalog | `id`, `slug` (unique), `name`, `description`, `category`, `is_active` |
| `group_memberships` | Group memberships per user | `id`, `group_id` → `community_groups`, `user_id` → `auth.users` |
| `event_attendance` | Event check-ins | `id`, `user_id`, `event_name`, `attended_at`, `verified`, `verified_at`, `verified_by` |
| `community_service_records` | Volunteer/service hours | `id`, `user_id`, `organization_name`, `hours`, `service_date`, `status`, `approved_at`, `approved_by` |
| `conversations` | Direct message threads | `id`, `type` (`direct`), `user1_id`, `user2_id` (ordered pair `user1_id < user2_id`) |
| `conversation_participants` | Thread membership & read state | `id`, `conversation_id`, `user_id`, `last_read_at` |
| `messages` | Chat messages (Realtime enabled) | `id`, `conversation_id`, `sender_id`, `body`, `is_read`, `read_at` |
| `message_attachments` | Uploaded message file metadata | `id`, `message_id`, `conversation_id`, `uploader_id`, `file_name`, `file_size`, `file_type`, `storage_path` |

### Storage Buckets
- `avatars` — public, 2 MB limit (`<user_id>/...`)
- `banners` — public, 4 MB limit (`<user_id>/...`)
- `message-attachments` — private, 10 MB limit (`<conversation_id>/...`)

### Key Functions & Triggers
- `handle_new_user()` (`on_auth_user_created` trigger on `auth.users`) — automatically creates a `public.profiles` row on signup.
- `get_group_member_counts()` — RPC returning active group member counts without exposing individual memberships.
- `get_or_create_direct_conversation(target_user_id)` — RPC that idempotently creates or fetches a direct conversation between two users.
- `is_conversation_participant(p_conversation_id, p_user_id)` — helper used by RLS policies on messaging & `message-attachments`.
- `prevent_profile_stat_edits()` — prevents client-side tampering with verified activity stats.
