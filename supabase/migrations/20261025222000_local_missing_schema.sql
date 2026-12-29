-- Local bootstrap for columns, tables, and storage buckets that existed in the
-- hosted Supabase project but were not captured in earlier migrations.

alter table public.profiles
  add column if not exists username text unique,
  add column if not exists avatar_url text,
  add column if not exists banner_url text,
  add column if not exists links jsonb not null default '[]'::jsonb;

create table if not exists public.community_groups (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique,
  name text not null,
  description text,
  category text,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

alter table public.community_groups enable row level security;

create table if not exists public.group_memberships (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references public.community_groups(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (group_id, user_id)
);

alter table public.group_memberships enable row level security;

drop policy if exists "Users can view their own group memberships" on public.group_memberships;
create policy "Users can view their own group memberships"
  on public.group_memberships for select using (auth.uid() = user_id);

drop policy if exists "Users can join groups" on public.group_memberships;
create policy "Users can join groups"
  on public.group_memberships for insert with check (auth.uid() = user_id);

drop policy if exists "Users can leave groups" on public.group_memberships;
create policy "Users can leave groups"
  on public.group_memberships for delete using (auth.uid() = user_id);

create table if not exists public.user_connections (
  id uuid primary key default gen_random_uuid(),
  requester_id uuid not null references auth.users(id) on delete cascade,
  receiver_id uuid not null references auth.users(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'accepted', 'declined')),
  created_at timestamptz not null default now()
);

alter table public.user_connections enable row level security;

drop policy if exists "Users can view own connections" on public.user_connections;
create policy "Users can view own connections"
  on public.user_connections for select
  using (auth.uid() = requester_id or auth.uid() = receiver_id);

drop policy if exists "Users can request connections" on public.user_connections;
create policy "Users can request connections"
  on public.user_connections for insert
  with check (auth.uid() = requester_id);

drop policy if exists "Users can update own connections" on public.user_connections;
create policy "Users can update own connections"
  on public.user_connections for update
  using (auth.uid() = requester_id or auth.uid() = receiver_id);

drop policy if exists "Users can delete own connections" on public.user_connections;
create policy "Users can delete own connections"
  on public.user_connections for delete
  using (auth.uid() = requester_id or auth.uid() = receiver_id);

create table if not exists public.event_attendance (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  verified boolean not null default false,
  created_at timestamptz not null default now()
);

alter table public.event_attendance enable row level security;

drop policy if exists "Users can view own event attendance" on public.event_attendance;
create policy "Users can view own event attendance"
  on public.event_attendance for select using (auth.uid() = user_id);

create table if not exists public.community_service_records (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  hours numeric not null default 0,
  status text not null default 'pending',
  created_at timestamptz not null default now()
);

alter table public.community_service_records enable row level security;

drop policy if exists "Users can view own service records" on public.community_service_records;
create policy "Users can view own service records"
  on public.community_service_records for select using (auth.uid() = user_id);

insert into storage.buckets (id, name, public)
values
  ('avatars', 'avatars', true),
  ('banners', 'banners', true)
on conflict (id) do nothing;
