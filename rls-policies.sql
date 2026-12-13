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
-- 2. Attribution columns: who created a shape, and when it was last edited.
--    Times are stored in UTC; the app renders them in New Zealand civil time
--    (Pacific/Auckland handles the NZST/NZDT switch automatically).
-- ---------------------------------------------------------------------------
alter table public.shapes add column if not exists created_by uuid default auth.uid();
alter table public.shapes add column if not exists created_by_email text;
alter table public.shapes add column if not exists updated_at timestamptz;

-- Backfill: rows created before attribution existed get their creation time
-- as the last-edit time; their creator is unknown.
update public.shapes set updated_at = created_at where updated_at is null;

-- Stamp the creator server-side (cannot be spoofed by the client) and set
-- updated_at on insert. Updates keep the original creator untouched.
create or replace function public.shapes_set_creator()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  new.created_by = coalesce(new.created_by, auth.uid());
  if new.created_by_email is null then
    select u.email into new.created_by_email
    from auth.users u
    where u.id = new.created_by;
  end if;
  new.updated_at = now();
  return new;
end $$;

drop trigger if exists shapes_set_creator on public.shapes;
create trigger shapes_set_creator
  before insert on public.shapes
  for each row execute function public.shapes_set_creator();

create or replace function public.shapes_touch_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end $$;

drop trigger if exists shapes_touch_updated_at on public.shapes;
create trigger shapes_touch_updated_at
  before update on public.shapes
  for each row execute function public.shapes_touch_updated_at();

-- ---------------------------------------------------------------------------
-- 3. Turn Row Level Security ON
--    Until this runs, ANYONE with the public anon key can read, insert,
--    update and delete every row. This is the fix for that.
-- ---------------------------------------------------------------------------
alter table public.shapes enable row level security;

-- ---------------------------------------------------------------------------
-- 4. Wipe every pre-existing policy on shapes first.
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
-- 5. Policy: every operation requires an authenticated (signed-in) user
-- ---------------------------------------------------------------------------
drop policy if exists "authenticated full access" on public.shapes;
create policy "authenticated full access"
  on public.shapes
  for all
  to authenticated
  using (true)
  with check (true);

-- ---------------------------------------------------------------------------
-- 6. Realtime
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
-- 7. Verify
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
