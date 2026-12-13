-- ============================================================================
-- Row Level Security for the wkt-six "shapes" table
--
-- Security model: the table is shared-editable by every signed-in user of
-- the project. Sign-ups are disabled (Authentication -> Providers -> email
-- -> "Disable new user signups"), so the set of accounts is exactly the one
-- you invite in the Supabase dashboard. Anonymous (logged-out) visitors and
-- anyone holding only the public anon key can do NOTHING.
--
-- Run this whole file in: Supabase Dashboard -> SQL Editor.
-- It is idempotent and safe to re-run.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. Table schema (skipped if it already exists; adjust if yours differs)
-- ---------------------------------------------------------------------------
create table if not exists public.shapes (
  id         uuid primary key default gen_random_uuid(),
  label      text        not null default 'Untitled Shape',
  wkt        text        not null,
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- 2. Turn Row Level Security ON
--    Until this runs, ANYONE with the public anon key can read, insert,
--    update and delete every row. This is the fix for that.
-- ---------------------------------------------------------------------------
alter table public.shapes enable row level security;

-- ---------------------------------------------------------------------------
-- 3. Wipe every pre-existing policy on shapes first.
--    A leftover permissive policy (e.g. an earlier "read for all") would keep
--    working on top of RLS and silently defeat this whole file.
-- ---------------------------------------------------------------------------
do $$
declare pol record;
begin
  for pol in
    select policyname from pg_policies
    where schemaname = 'public' and tablename = 'shapes'
  loop
    execute format('drop policy if exists %I on public.shapes', pol.policyname);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- 4. Policy: every operation requires an authenticated (signed-in) user
-- ---------------------------------------------------------------------------
drop policy if exists "authenticated full access" on public.shapes;
create policy "authenticated full access"
  on public.shapes
  for all
  to authenticated
  using (true)
  with check (true);

-- ---------------------------------------------------------------------------
-- 5. Realtime
--    postgres_changes broadcasts respect RLS, so signed-in subscribers keep
--    receiving changes and anonymous listeners now receive nothing. The
--    table must be in the supabase_realtime publication.
-- ---------------------------------------------------------------------------
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename  = 'shapes'
  ) then
    alter publication supabase_realtime add table public.shapes;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 6. Verify
-- ---------------------------------------------------------------------------
-- In the SQL editor:
--   select * from pg_policies where tablename = 'shapes';
--   -> one row: "authenticated full access", cmd ALL, roles {authenticated}
--
-- From any machine WITHOUT signing in (expect an empty array [] or a 401,
-- never shape data):
--   curl "https://<project-ref>.supabase.co/rest/v1/shapes?select=id&limit=3" \
--     -H "apikey: <ANON_KEY>" -H "Authorization: Bearer <ANON_KEY>"
--
-- In the app: sign in and confirm shapes still load, save, edit and delete,
-- and that realtime updates still appear in a second browser window.
