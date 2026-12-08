-- =====================================================================
-- ScheduledWork: database setup (migration 1)
--
-- Run this once in Supabase: Dashboard -> SQL Editor -> New query ->
-- paste the whole file -> Run. It is safe to read top to bottom; every
-- block has a plain-English comment. docs/DATABASE.md explains more.
--
-- Big picture
--   employees          the people you schedule
--   weeks              one row per Monday you have planned
--   schedule_versions  every saved version of a week (draft, finalized...)
--   shifts             the actual shifts, each belonging to one version
--   audit_log          who did what, and when
--   profiles           one row per login, holding the role (admin/staff)
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. Custom types: a fixed list of allowed words for a column.
--    Postgres rejects anything not in the list, so typos can't sneak in.
-- ---------------------------------------------------------------------
create type public.app_role as enum ('admin', 'staff');

-- draft     = being edited, never finalized
-- finalized = locked, the official schedule for that week
-- revised   = an editable copy made after a week was finalized
-- archived  = an older finalized version, replaced by a newer one
create type public.version_status as enum ('draft', 'finalized', 'revised', 'archived');


-- ---------------------------------------------------------------------
-- 2. Tables
-- ---------------------------------------------------------------------

-- One profile per Supabase login. auth.users is Supabase's own table of
-- accounts; "references" links the two so a profile can't exist alone.
create table public.profiles (
  id           uuid primary key references auth.users (id) on delete cascade,
  display_name text,
  role         public.app_role not null default 'staff',
  employee_id  uuid,                      -- later: link a staff login to an employee
  created_at   timestamptz not null default now()
);

-- owner_id says whose data a row is. "default auth.uid()" fills it with
-- the signed-in user's id automatically, so the app never has to send it.
create table public.employees (
  id          uuid primary key default gen_random_uuid(),
  owner_id    uuid not null default auth.uid() references auth.users (id) on delete cascade,
  client_id   text not null,              -- the id the app uses in the browser (e.g. "e0")
  name        text not null check (length(btrim(name)) between 1 and 80),
  color       text not null default '#0a6cf0' check (color ~ '^#[0-9a-fA-F]{6}$'),
  active      boolean not null default true,  -- removed people are hidden, not deleted,
                                              -- so old schedules still show their name
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  unique (owner_id, client_id)            -- prevents duplicates when syncing
);

alter table public.profiles
  add constraint profiles_employee_id_fkey
  foreign key (employee_id) references public.employees (id) on delete set null;

create table public.weeks (
  id          uuid primary key default gen_random_uuid(),
  owner_id    uuid not null default auth.uid() references auth.users (id) on delete cascade,
  week_start  date not null check (extract(isodow from week_start) = 1),  -- must be a Monday
  created_at  timestamptz not null default now(),
  unique (owner_id, week_start)           -- one row per week, never two
);

create table public.schedule_versions (
  id            uuid primary key default gen_random_uuid(),
  week_id       uuid not null references public.weeks (id) on delete cascade,
  owner_id      uuid not null default auth.uid() references auth.users (id) on delete cascade,
  version_no    int  not null check (version_no > 0),
  status        public.version_status not null default 'draft',
  based_on      uuid references public.schedule_versions (id) on delete set null,
  note          text,
  settings      jsonb not null default '{}'::jsonb,  -- message options (greeting, totals...)
  created_by    uuid default auth.uid() references auth.users (id) on delete set null,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  finalized_at  timestamptz,
  finalized_by  uuid references auth.users (id) on delete set null,
  unique (week_id, version_no)
);

-- "Partial unique indexes": rules that apply only to some rows.
-- At most ONE editable version per week, and at most ONE current finalized one.
create unique index schedule_versions_one_open_per_week
  on public.schedule_versions (week_id) where status in ('draft', 'revised');
create unique index schedule_versions_one_finalized_per_week
  on public.schedule_versions (week_id) where status = 'finalized';

create table public.shifts (
  id           uuid primary key default gen_random_uuid(),
  version_id   uuid not null references public.schedule_versions (id) on delete cascade,
  owner_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  employee_id  uuid references public.employees (id) on delete restrict,  -- null = not assigned yet
  day_index    smallint not null check (day_index between 0 and 6),     -- 0 = Monday
  start_min    smallint not null check (start_min between 0 and 1439),  -- minutes after midnight
  end_min      smallint not null check (end_min between 0 and 1439),    -- end <= start means overnight
  position     smallint not null default 0,                             -- order within the day
  created_at   timestamptz not null default now()
);

create table public.audit_log (
  id          bigint generated always as identity primary key,
  owner_id    uuid references auth.users (id) on delete cascade,
  table_name  text not null,
  record_id   uuid,
  week_start  date,
  action      text not null,            -- e.g. 'created draft', 'finalized v2'
  changed_by  uuid default auth.uid(),
  changed_at  timestamptz not null default now(),
  details     jsonb
);

-- Indexes make common lookups fast (like a book's index).
create index shifts_version_id_idx      on public.shifts (version_id);
create index shifts_employee_id_idx     on public.shifts (employee_id);
create index versions_week_id_idx       on public.schedule_versions (week_id);
create index versions_owner_status_idx  on public.schedule_versions (owner_id, status);
create index audit_owner_time_idx       on public.audit_log (owner_id, changed_at desc);
create index employees_owner_idx        on public.employees (owner_id);


-- ---------------------------------------------------------------------
-- 3. Small helper functions
-- ---------------------------------------------------------------------

-- Length of a shift in minutes; handles overnight shifts (10 PM - 6 AM = 480).
create function public.shift_minutes(p_start int, p_end int)
returns int language sql immutable as $$
  select case when p_end = p_start then 0
              when p_end > p_start then p_end - p_start
              else p_end + 1440 - p_start end
$$;

-- Is the signed-in user an admin? "security definer" lets it read profiles
-- even though profiles has its own security rules; "search_path = ''"
-- is a safety setting Supabase recommends for such functions.
create function public.is_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles where id = auth.uid() and role = 'admin')
$$;

-- For future staff logins: which employee is this login?
create function public.my_employee_id()
returns uuid language sql stable security definer set search_path = '' as $$
  select employee_id from public.profiles where id = auth.uid()
$$;


-- ---------------------------------------------------------------------
-- 4. Triggers: code the database runs automatically on every change
-- ---------------------------------------------------------------------

-- 4a. Keep updated_at current.
create function public.set_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;

create trigger employees_updated_at before update on public.employees
  for each row execute function public.set_updated_at();
create trigger versions_updated_at before update on public.schedule_versions
  for each row execute function public.set_updated_at();

-- 4b. Create a profile automatically when someone signs up.
--     Everyone starts as 'staff'; you promote yourself to admin once (see docs).
create function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, display_name)
  values (new.id, coalesce(new.raw_user_meta_data ->> 'full_name', new.email));
  return new;
end $$;

create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- 4c. Protect finalized versions. This runs inside the database, so even a
--     bug in the app (or someone calling the API directly) can't change them.
create function public.protect_versions()
returns trigger language plpgsql as $$
begin
  if tg_op = 'DELETE' then
    if old.status in ('finalized', 'archived') then
      raise exception 'Finalized and archived versions are permanent and cannot be deleted';
    end if;
    return old;
  end if;

  -- UPDATE: only these status moves are allowed
  if new.status <> old.status and not (
       (old.status in ('draft', 'revised') and new.status = 'finalized')
    or (old.status = 'finalized' and new.status = 'archived')) then
    raise exception 'Status cannot change from % to %', old.status, new.status;
  end if;

  if old.status = 'archived' then
    raise exception 'Archived versions are read-only';
  end if;

  if old.status = 'finalized' and (
       new.status <> 'archived'
    or new.settings is distinct from old.settings
    or new.note is distinct from old.note
    or new.week_id <> old.week_id
    or new.version_no <> old.version_no
    or new.finalized_at is distinct from old.finalized_at) then
    raise exception 'Finalized versions are read-only. Create a new revision to make changes.';
  end if;

  if new.week_id <> old.week_id or new.version_no <> old.version_no or new.owner_id <> old.owner_id then
    raise exception 'week, version number and owner cannot be changed';
  end if;
  return new;
end $$;

create trigger versions_protect before update or delete on public.schedule_versions
  for each row execute function public.protect_versions();

-- Shifts inside a finalized or archived version can't be added, changed or removed.
create function public.protect_shifts()
returns trigger language plpgsql as $$
declare v_status public.version_status;
begin
  select status into v_status from public.schedule_versions
   where id = case when tg_op = 'DELETE' then old.version_id else new.version_id end;
  if v_status in ('finalized', 'archived') then
    raise exception 'Shifts in a % version cannot be changed. Create a new revision.', v_status;
  end if;
  if tg_op = 'UPDATE' and new.version_id <> old.version_id then
    raise exception 'A shift cannot move to another version';
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;

create trigger shifts_protect before insert or update or delete on public.shifts
  for each row execute function public.protect_shifts();

-- 4d. Audit trail. Written by triggers with "security definer", so users
--     can read their audit log but can never edit or delete it.
create function public.audit_versions()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_week date;
  v_row  public.schedule_versions;
  v_action text;
begin
  v_row := case when tg_op = 'DELETE' then old else new end;
  select week_start into v_week from public.weeks where id = v_row.week_id;

  if tg_op = 'INSERT' then
    v_action := case when v_row.based_on is null then 'created draft' else 'created revision' end;
  elsif tg_op = 'DELETE' then
    v_action := 'discarded ' || old.status::text;
  elsif new.status <> old.status then
    v_action := new.status::text;            -- 'finalized' or 'archived'
  else
    return new;                              -- ordinary autosaves are not logged
  end if;

  insert into public.audit_log (owner_id, table_name, record_id, week_start, action, details)
  values (v_row.owner_id, 'schedule_versions', v_row.id, v_week, v_action || ' v' || v_row.version_no,
          jsonb_build_object('version_no', v_row.version_no, 'status', v_row.status, 'note', v_row.note));
  return case when tg_op = 'DELETE' then old else new end;
end $$;

create trigger versions_audit after insert or update or delete on public.schedule_versions
  for each row execute function public.audit_versions();

create function public.audit_employees()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_action text;
begin
  if tg_op = 'INSERT' then v_action := 'added employee ' || new.name;
  elsif tg_op = 'DELETE' then v_action := 'deleted employee ' || old.name;
  elsif new.name <> old.name then v_action := 'renamed ' || old.name || ' to ' || new.name;
  elsif new.active <> old.active then v_action := case when new.active then 'restored ' else 'removed ' end || new.name;
  elsif new.color <> old.color then v_action := 'changed colour of ' || new.name;
  else return new;
  end if;
  insert into public.audit_log (owner_id, table_name, record_id, action)
  values (coalesce(new.owner_id, old.owner_id), 'employees', coalesce(new.id, old.id), v_action);
  return case when tg_op = 'DELETE' then old else new end;
end $$;

create trigger employees_audit after insert or update or delete on public.employees
  for each row execute function public.audit_employees();


-- ---------------------------------------------------------------------
-- 5. Row Level Security (RLS)
--    With RLS on, a table returns NOTHING unless a policy allows it.
--    Guests (the "anon" role) get no policies, so they see nothing.
-- ---------------------------------------------------------------------
alter table public.profiles          enable row level security;
alter table public.employees         enable row level security;
alter table public.weeks             enable row level security;
alter table public.schedule_versions enable row level security;
alter table public.shifts            enable row level security;
alter table public.audit_log         enable row level security;

-- Profiles: you can read your own profile. Roles are changed only by you in
-- the SQL editor, never from the app, so nobody can make themselves admin.
create policy "read own profile" on public.profiles
  for select to authenticated using (id = auth.uid());

-- Admin: full access to their own rows.
create policy "admin manages own employees" on public.employees
  for all to authenticated
  using (owner_id = auth.uid() and public.is_admin())
  with check (owner_id = auth.uid() and public.is_admin());

create policy "admin manages own weeks" on public.weeks
  for all to authenticated
  using (owner_id = auth.uid() and public.is_admin())
  with check (owner_id = auth.uid() and public.is_admin());

create policy "admin manages own versions" on public.schedule_versions
  for all to authenticated
  using (owner_id = auth.uid() and public.is_admin())
  with check (owner_id = auth.uid() and public.is_admin());

create policy "admin manages own shifts" on public.shifts
  for all to authenticated
  using (owner_id = auth.uid() and public.is_admin())
  with check (owner_id = auth.uid() and public.is_admin());

create policy "admin reads own audit log" on public.audit_log
  for select to authenticated
  using (owner_id = auth.uid() and public.is_admin());

-- Staff (for later): read-only access to their OWN shifts in FINALIZED weeks.
-- Nobody is staff-linked until you set profiles.employee_id, so these do nothing yet.
-- The two helper functions look across tables with "security definer"; doing that
-- directly inside the policies would make the policies check each other forever.
create function public.staff_version_ids()
returns setof uuid language sql stable security definer set search_path = '' as $$
  select distinct v.id
    from public.schedule_versions v
    join public.shifts s on s.version_id = v.id
   where v.status = 'finalized'
     and s.employee_id = public.my_employee_id()
$$;

create function public.staff_week_ids()
returns setof uuid language sql stable security definer set search_path = '' as $$
  select distinct v.week_id
    from public.schedule_versions v
   where v.id in (select public.staff_version_ids())
$$;

create policy "staff read own finalized shifts" on public.shifts
  for select to authenticated
  using (employee_id = public.my_employee_id()
         and version_id in (select public.staff_version_ids()));

create policy "staff read finalized versions they work in" on public.schedule_versions
  for select to authenticated
  using (id in (select public.staff_version_ids()));

create policy "staff read weeks they work in" on public.weeks
  for select to authenticated
  using (id in (select public.staff_week_ids()));

create policy "staff read own employee row" on public.employees
  for select to authenticated
  using (id = public.my_employee_id());

-- Guests: remove even the basic table permissions, as a second lock.
revoke all on public.profiles, public.employees, public.weeks,
              public.schedule_versions, public.shifts, public.audit_log from anon;


-- ---------------------------------------------------------------------
-- 6. App functions (called from the app with supabase.rpc('name', {...}))
--    "security invoker" = they run as the signed-in user, so every RLS
--    rule above still applies. Each one is a single transaction: it all
--    succeeds or nothing changes.
-- ---------------------------------------------------------------------

-- Internal: get (or create) the week row for a Monday.
create function public.ensure_week(p_week_start date)
returns uuid language plpgsql security invoker set search_path = '' as $$
declare v_id uuid;
begin
  if not public.is_admin() then raise exception 'Only an admin can save schedules'; end if;
  insert into public.weeks (week_start) values (p_week_start)
  on conflict (owner_id, week_start) do nothing;
  select id into v_id from public.weeks where owner_id = auth.uid() and week_start = p_week_start;
  return v_id;
end $$;

-- Save the editable draft of a week (the app calls this a few seconds after
-- each change). p_employees: [{client_id, name, color}], p_shifts:
-- [{emp: client_id or null, day, start, end}]. p_expected_updated_at
-- protects against two devices overwriting each other.
create function public.save_week(
  p_week_start date,
  p_employees jsonb,
  p_shifts jsonb,
  p_settings jsonb default '{}'::jsonb,
  p_expected_updated_at timestamptz default null)
returns public.schedule_versions
language plpgsql security invoker set search_path = '' as $$
declare
  v_week uuid;
  v_ver  public.schedule_versions;
  v_next int;
begin
  v_week := public.ensure_week(p_week_start);

  -- 1) Upsert employees: insert new ones, update names/colours of known ones.
  insert into public.employees (client_id, name, color, active)
  select e ->> 'client_id', btrim(e ->> 'name'), coalesce(e ->> 'color', '#0a6cf0'), true
    from jsonb_array_elements(coalesce(p_employees, '[]'::jsonb)) e
  on conflict (owner_id, client_id) do update
     set name = excluded.name, color = excluded.color, active = true
   where (public.employees.name, public.employees.color, public.employees.active)
         is distinct from (excluded.name, excluded.color, true);

  -- 2) Find the editable version; lock the row so two saves can't interleave.
  select * into v_ver from public.schedule_versions
   where week_id = v_week and status in ('draft', 'revised') for update;

  if not found then
    if exists (select 1 from public.schedule_versions where week_id = v_week and status = 'finalized') then
      raise exception 'WEEK_FINALIZED: this week is finalized. Create a new revision to edit it.';
    end if;
    select coalesce(max(version_no), 0) + 1 into v_next from public.schedule_versions where week_id = v_week;
    insert into public.schedule_versions (week_id, version_no, status, settings)
    values (v_week, v_next, 'draft', coalesce(p_settings, '{}'::jsonb))
    returning * into v_ver;
  elsif p_expected_updated_at is not null and v_ver.updated_at <> p_expected_updated_at then
    raise exception 'SAVE_CONFLICT: this week was changed on another device';
  end if;

  -- 3) Replace the draft's shifts with what the app sent.
  delete from public.shifts where version_id = v_ver.id;
  insert into public.shifts (version_id, employee_id, day_index, start_min, end_min, position)
  select v_ver.id, emp.id, (s ->> 'day')::smallint, (s ->> 'start')::smallint,
         (s ->> 'end')::smallint, (ord - 1)::smallint
    from jsonb_array_elements(coalesce(p_shifts, '[]'::jsonb)) with ordinality as t(s, ord)
    left join public.employees emp
      on emp.owner_id = auth.uid() and emp.client_id = s ->> 'emp';

  update public.schedule_versions set settings = coalesce(p_settings, settings)
   where id = v_ver.id returning * into v_ver;
  return v_ver;
end $$;

-- Lock the current draft as the official schedule. Any previous finalized
-- version becomes 'archived' (kept forever, just not current).
create function public.finalize_week(p_week_start date, p_note text default null)
returns public.schedule_versions
language plpgsql security invoker set search_path = '' as $$
declare
  v_week uuid;
  v_ver  public.schedule_versions;
begin
  v_week := public.ensure_week(p_week_start);
  select * into v_ver from public.schedule_versions
   where week_id = v_week and status in ('draft', 'revised') for update;
  if not found then raise exception 'NOTHING_TO_FINALIZE: there is no draft for this week'; end if;

  update public.schedule_versions set status = 'archived'
   where week_id = v_week and status = 'finalized';

  if p_note is not null then
    update public.schedule_versions set note = p_note where id = v_ver.id;
  end if;
  update public.schedule_versions
     set status = 'finalized', finalized_at = now(), finalized_by = auth.uid()
   where id = v_ver.id returning * into v_ver;
  return v_ver;
end $$;

-- Copy a version (the current finalized one by default) into a new
-- editable 'revised' version. The original is never touched.
create function public.new_revision(p_week_start date, p_from_version uuid default null)
returns public.schedule_versions
language plpgsql security invoker set search_path = '' as $$
declare
  v_week uuid;
  v_src  public.schedule_versions;
  v_open public.schedule_versions;
  v_new  public.schedule_versions;
  v_next int;
begin
  v_week := public.ensure_week(p_week_start);

  if p_from_version is null then
    select * into v_src from public.schedule_versions where week_id = v_week and status = 'finalized';
  else
    select * into v_src from public.schedule_versions where id = p_from_version and week_id = v_week;
  end if;
  if not found then raise exception 'NO_SOURCE: version not found for this week'; end if;

  -- If an editable version already exists, it is replaced by this copy
  -- only when restoring a specific version; otherwise just return it.
  select * into v_open from public.schedule_versions
   where week_id = v_week and status in ('draft', 'revised') for update;
  if found then
    if p_from_version is null then return v_open; end if;
    delete from public.schedule_versions where id = v_open.id;
  end if;

  select coalesce(max(version_no), 0) + 1 into v_next from public.schedule_versions where week_id = v_week;
  insert into public.schedule_versions (week_id, version_no, status, based_on, settings, note)
  values (v_week, v_next, 'revised', v_src.id, v_src.settings,
          case when p_from_version is null then null else 'Restored from v' || v_src.version_no end)
  returning * into v_new;

  insert into public.shifts (version_id, employee_id, day_index, start_min, end_min, position)
  select v_new.id, employee_id, day_index, start_min, end_min, position
    from public.shifts where version_id = v_src.id;
  return v_new;
end $$;

-- Throw away the editable draft/revision of a week (finalized ones stay).
create function public.discard_draft(p_week_start date)
returns void language plpgsql security invoker set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Only an admin can discard drafts'; end if;
  delete from public.schedule_versions v
   using public.weeks w
   where w.id = v.week_id and w.owner_id = auth.uid() and w.week_start = p_week_start
     and v.status in ('draft', 'revised');
end $$;

-- Hide an employee (history keeps them).
create function public.remove_employee(p_client_id text)
returns void language plpgsql security invoker set search_path = '' as $$
begin
  update public.employees set active = false
   where owner_id = auth.uid() and client_id = p_client_id and active;
end $$;


-- ---------------------------------------------------------------------
-- 7. Analytics view: hours per employee per finalized week.
--    "security_invoker" makes the view obey the same RLS rules.
-- ---------------------------------------------------------------------
create view public.employee_week_hours with (security_invoker = on) as
select w.owner_id,
       w.week_start,
       v.id          as version_id,
       v.version_no,
       e.id          as employee_id,
       e.client_id,
       e.name,
       e.color,
       count(*)::int as shift_count,
       round(sum(public.shift_minutes(s.start_min, s.end_min)) / 60.0, 2) as hours,
       array_agg(distinct s.day_index order by s.day_index) as days
  from public.shifts s
  join public.schedule_versions v on v.id = s.version_id and v.status = 'finalized'
  join public.weeks w on w.id = v.week_id
  join public.employees e on e.id = s.employee_id
 group by w.owner_id, w.week_start, v.id, v.version_no, e.id, e.client_id, e.name, e.color;


-- ---------------------------------------------------------------------
-- 8. Function permissions: signed-in users only, never guests.
-- ---------------------------------------------------------------------
revoke execute on function
  public.ensure_week(date),
  public.save_week(date, jsonb, jsonb, jsonb, timestamptz),
  public.finalize_week(date, text),
  public.new_revision(date, uuid),
  public.discard_draft(date),
  public.remove_employee(text),
  public.is_admin(),
  public.my_employee_id(),
  public.staff_version_ids(),
  public.staff_week_ids()
from public, anon;

grant execute on function
  public.ensure_week(date),
  public.save_week(date, jsonb, jsonb, jsonb, timestamptz),
  public.finalize_week(date, text),
  public.new_revision(date, uuid),
  public.discard_draft(date),
  public.remove_employee(text),
  public.is_admin(),
  public.my_employee_id(),
  public.staff_version_ids(),
  public.staff_week_ids()
to authenticated;

revoke all on public.employee_week_hours from anon;
