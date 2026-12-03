-- ============================================================
-- Trinetra — one-shot bootstrap for a fresh Supabase project
--
-- Supabase Dashboard → SQL Editor → New query → paste → Run
--
-- Creates every table, index, RLS policy and the station seed
-- rows the app needs. Safe to re-run (idempotent).
--
-- After running this, still do the two dashboard steps:
--   1. Authentication → Providers → enable Google (and/or Email)
--   2. Authentication → URL Configuration → add your site URL to
--      the Redirect URLs list, e.g. https://trinetra-rouge.vercel.app
-- ============================================================

-- ── Stations: fixed monitoring nodes ─────────────────────────────
create table if not exists public.stations (
  id          text primary key,
  name        text not null,
  lat         double precision not null,
  lng         double precision not null,
  created_at  timestamptz default now()
);

-- ── Readings: exactly what the ESP32 posted, untouched ──────────
create table if not exists public.readings (
  id                bigint generated always as identity primary key,
  station_id        text references public.stations(id),
  temperature       double precision,
  humidity          double precision,
  mq135_raw         integer,
  dust_density      double precision,
  recorded_at       timestamptz default now()
);

create index if not exists readings_station_time_idx
  on public.readings (station_id, recorded_at desc);

-- ── Processed readings: the same rows enriched by the models ────
create table if not exists public.processed_readings (
  id                bigint generated always as identity primary key,
  reading_id        bigint references public.readings(id) on delete cascade,
  station_id        text references public.stations(id),
  temperature       double precision,
  humidity          double precision,
  pm25_ug_m3        double precision,
  pm10_ug_m3        double precision,
  aqi               integer,
  source            text,              -- ambient/traffic/indoor/industrial
  source_confidence double precision,
  thermal_comfort   text,              -- Comfortable/Warm/Hot & Humid
  processed_at      timestamptz default now()
);

create index if not exists processed_station_time_idx
  on public.processed_readings (station_id, processed_at desc);

create unique index if not exists processed_reading_id_idx
  on public.processed_readings (reading_id);

-- ── Profiles: display name for the signed-in user ───────────────
create table if not exists public.profiles (
  id         uuid primary key references auth.users(id) on delete cascade,
  full_name  text,
  avatar_url text,
  updated_at timestamptz default now()
);

-- ── RLS ──────────────────────────────────────────────────────────
alter table public.stations enable row level security;
alter table public.readings enable row level security;
alter table public.processed_readings enable row level security;
alter table public.profiles enable row level security;

drop policy if exists "stations public read" on public.stations;
create policy "stations public read" on public.stations
  for select using (true);

drop policy if exists "readings public read" on public.readings;
create policy "readings public read" on public.readings
  for select using (true);

drop policy if exists "readings anon insert" on public.readings;
create policy "readings anon insert" on public.readings
  for insert to anon with check (true);

drop policy if exists "processed public read" on public.processed_readings;
create policy "processed public read" on public.processed_readings
  for select using (true);

drop policy if exists "processed anon insert" on public.processed_readings;
create policy "processed anon insert" on public.processed_readings
  for insert to anon with check (true);

drop policy if exists "processed authenticated insert" on public.processed_readings;
create policy "processed authenticated insert" on public.processed_readings
  for insert to authenticated with check (true);

drop policy if exists "profiles select own" on public.profiles;
create policy "profiles select own" on public.profiles
  for select using (auth.uid() = id);

drop policy if exists "profiles insert own" on public.profiles;
create policy "profiles insert own" on public.profiles
  for insert with check (auth.uid() = id);

drop policy if exists "profiles update own" on public.profiles;
create policy "profiles update own" on public.profiles
  for update using (auth.uid() = id) with check (auth.uid() = id);

-- Auto-create a profile row whenever a new user signs up
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, full_name, avatar_url)
  values (new.id,
          new.raw_user_meta_data->>'full_name',
          new.raw_user_meta_data->>'avatar_url')
  on conflict (id) do nothing;
  return new;
end; $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ── Seed the monitoring nodes ────────────────────────────────────
-- Device 1 uses its real physical location. Replace Device 2's
-- coordinates (and add more rows) for your actual deployment.
insert into public.stations (id, name, lat, lng) values
  ('station_01', 'Device 1', 19.07522, 72.90003),
  ('station_02', 'Device 2', 19.07300, 72.88800)
on conflict (id) do update
  set name = excluded.name, lat = excluded.lat, lng = excluded.lng;

-- ── Verify ───────────────────────────────────────────────────────
select 'stations' as table_name, count(*) as rows from public.stations
union all select 'readings', count(*) from public.readings
union all select 'processed_readings', count(*) from public.processed_readings
union all select 'profiles', count(*) from public.profiles;
