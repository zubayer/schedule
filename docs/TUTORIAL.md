# Build It Yourself: Supabase & SQL for ScheduledWork

Dec 7, 2026 · Sams Zubayer Mridha

> Live, editable version: [Claude doc](https://claude.ai/artifact/UpFScwmRzP4Q7X8QW4cuZD). Companion reference: [DATABASE.md](DATABASE.md).

By the end of this tutorial you will be able to design a database, protect it, write its logic, and connect a web page to it, all in Supabase, using the exact pieces that run ScheduledWork.

## How to use this tutorial

**Who it's for.** You can read a `SELECT` and you understand what a schedule app should do. What's new is everything around the query: how tables are designed, how logins and security work, and how a web page talks to the database. This tutorial covers exactly that.

**How it's built.** Twelve parts, each with the idea in plain words, the real SQL or code, and a hands-on exercise. Do them in order; each part uses what the last one built. Type the code yourself rather than copying: your fingers learn what your eyes skip.

**Set up a practice project first (5 minutes, free).** Never practise on the live ScheduledWork database. The free plan allows 2 active projects, so:

1. Go to [supabase.com/dashboard](https://supabase.com/dashboard) → **New project**.
2. Name it `practice`, choose the same organization, a US East region, and save the database password.
3. Wait about 2 minutes until it shows as healthy.

Everything in Parts 3 to 9 happens in `practice`. If you break it, delete it and make a new one; that's what it's for.

**What you'll be able to do at the end:**

- [ ] Create tables with the right types, keys and rules
- [ ] Insert, read, update and delete data, including joins and totals
- [ ] Add logins and give each user a profile
- [ ] Lock data down with Row Level Security and prove it works
- [ ] Write database functions that save several things at once
- [ ] Write triggers that protect records and keep an audit log
- [ ] Build a small web page that signs in and reads and writes data
- [ ] Read ScheduledWork's code and explain every piece of it

## Part 1 – The big picture

A web app with a database is four pieces passing messages: your web page, Supabase's front door (the API), the login service (Auth), and the database itself (PostgreSQL).

| Piece | What it is | In ScheduledWork |
| --- | --- | --- |
| Web page | HTML + JavaScript running in the phone's browser | `index.html` on Netlify / GitHub Pages |
| supabase-js | A JavaScript library that turns code like `sb.from('shifts').select()` into web requests | loaded from a CDN at the bottom of the page |
| Supabase API | Supabase's front door. It checks who you are, then passes your request to the database | `https://qfazuykyzimnvivpreve.supabase.co` |
| Auth | Supabase's login service: sign-up, sign-in, passwords, Google | the **Sign in** sheet |
| PostgreSQL | The actual database: tables, rules, functions, triggers | the 6 tables, policies and functions you saw |

**One tap, start to finish.** When you tap "10 AM – 8 PM" on Kader's shift:

1. The page updates the screen and saves a copy in the browser (localStorage).
2. About one second later it calls `sb.rpc('save_week', {...})`.
3. supabase-js sends a web request to the API, carrying the **publishable key** (says which project) and your **login token** (says who you are).
4. The API reads the token and tells PostgreSQL: "this request is from user 05644f7f…, role `authenticated`".
5. PostgreSQL runs `save_week()`. Every row it touches is checked by **Row Level Security** and **triggers**.
6. The answer travels back, and the page shows the green **Saved** dot.

**The key insight:** the web page is never trusted. Anyone can open the browser's developer tools and change JavaScript. All real protection lives in the database (Parts 6 to 8), and that is why it's safe for the publishable key to be public.

## Part 2 – A tour of the Supabase dashboard

Seven screens do almost all the work; learn where they are before writing any SQL.

| Screen (left sidebar) | What you do there | Used in ScheduledWork for |
| --- | --- | --- |
| **Table Editor** | See and edit rows like a spreadsheet | checking employees and shifts by eye |
| **SQL Editor** | Write and run SQL; save queries as snippets | running the 3 migration files |
| **Authentication → Users** | See every account, confirm or delete users | your account samszubayer@gmail.com |
| **Authentication → Sign In / Providers, URL Configuration** | Turn sign-ups on/off, enable Google, set redirect links | turning off public sign-ups |
| **Database → Tables, Functions, Triggers, Policies** | Browse the structure you created | seeing the 10 policies and the triggers |
| **Project Settings → API Keys** | Copy the project URL and publishable key | the two values in `index.html` |
| **Advisors** (Security, Performance) | Automatic checks for mistakes | the 12 warnings fixed in migration 2 |

**Exercise 2.1 (10 minutes).** In your `practice` project:

1. Open each screen in the table above once.
2. In **SQL Editor**, run `select now(), current_user, version();`. You'll see the server time, the user `postgres`, and the PostgreSQL version.
3. In **Project Settings → API Keys**, find the publishable key (`sb_publishable_…`) and the secret key. The secret key bypasses all security, so it must never go in a web page.

**Two things the SQL Editor does that the app never can:** it runs as the database owner (`postgres`), so Row Level Security doesn't apply there, and it can change the structure (create tables, policies). Your web app always runs as a signed-in user with rules applied.

## Part 3 – Building tables with SQL

A table is a spreadsheet with strict rules: every column has one type, and the database refuses anything that breaks a rule. The SQL that creates structure is called **DDL** (data definition language).

**The building blocks**

| Piece | Example | What it guarantees |
| --- | --- | --- |
| Type | `text`, `int`, `smallint`, `boolean`, `date`, `timestamptz`, `uuid`, `jsonb` | a date column can only hold dates |
| Primary key | `id uuid primary key default gen_random_uuid()` | every row has a unique, permanent ID |
| Default | `created_at timestamptz not null default now()` | filled in automatically |
| Not null | `name text not null` | can't be left empty |
| Check | `check (day_index between 0 and 6)` | only valid values get in |
| Foreign key | `employee_id uuid references employees(id)` | can't point at a person who doesn't exist |
| Unique | `unique (owner_id, week_start)` | no duplicates, for example one row per week |
| Index | `create index on shifts (employee_id)` | fast lookups, like a book's index |
| Enum | `create type status as enum ('draft','finalized')` | a fixed list of allowed words |

**Why `uuid` instead of 1, 2, 3?** A UUID such as `05644f7f-fe48-…` can be created anywhere (in the browser, on two phones) without ever clashing, and nobody can guess the next one.

**Why `timestamptz`?** It stores the exact moment, including the time zone. 10:46 PM in Lubbock is shown correctly in any other time zone.

**What `on delete` means on a foreign key:** `cascade` deletes the children too (delete a week and its shifts go); `restrict` refuses (you can't delete an employee who has shifts); `set null` keeps the child but clears the link.

**Exercise 3.1 – build a mini schedule database.** In `practice` → SQL Editor, type and run:

```sql
create table public.employees (
  id         uuid primary key default gen_random_uuid(),
  name       text not null check (length(btrim(name)) between 1 and 80),
  color      text not null default '#0a6cf0' check (color ~ '^#[0-9a-fA-F]{6}$'),
  active     boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.weeks (
  id         uuid primary key default gen_random_uuid(),
  week_start date not null unique check (extract(isodow from week_start) = 1)  -- Mondays only
);

create table public.shifts (
  id          uuid primary key default gen_random_uuid(),
  week_id     uuid not null references public.weeks(id) on delete cascade,
  employee_id uuid references public.employees(id) on delete restrict,
  day_index   smallint not null check (day_index between 0 and 6),   -- 0 = Monday
  start_min   smallint not null check (start_min between 0 and 1439), -- minutes after midnight
  end_min     smallint not null check (end_min between 0 and 1439)
);

create index shifts_week_idx on public.shifts (week_id);
create index shifts_employee_idx on public.shifts (employee_id);
```

Then open **Table Editor**: you'll see the three empty tables.

**Exercise 3.2 – try to break the rules.** Run each line on its own and read the error. Each one is the database protecting you:

```sql
insert into public.weeks (week_start) values ('2026-12-08');            -- a Tuesday: check fails
insert into public.employees (name, color) values ('', '#0a6cf0');      -- empty name: check fails
insert into public.employees (name, color) values ('Jaya', 'green');     -- bad colour: check fails
insert into public.shifts (week_id, day_index, start_min, end_min)
  values (gen_random_uuid(), 0, 600, 1200);                           -- week doesn't exist: foreign key fails
```

**Changing a table later** uses `alter table`: `alter table public.employees add column phone text;` adds a column, and `drop table` removes a table and all its data, so treat that one with care.

## Part 4 – Working with data

Four commands do everything an app does to data, often called **CRUD**: `insert` (create), `select` (read), `update` and `delete`. You already know `select`; the other three follow the same pattern.

**Exercise 4.1 – fill your tables with this week's real schedule.** `returning` shows what was saved, and `with` gives a query's result a name you can reuse:

```sql
insert into public.employees (name, color) values
  ('Kader Bhai', '#0a6cf0'), ('Sadia', '#e5322d'), ('Jaya', '#1e9e4a'), ('Zubayer', '#e07800')
returning id, name;

insert into public.weeks (week_start) values ('2026-12-07') returning *;

with w as (select id from public.weeks where week_start = '2026-12-07'),
     e as (select id, name from public.employees)
insert into public.shifts (week_id, employee_id, day_index, start_min, end_min)
select w.id, e.id, s.day, s.st, s.en
from w, (values
  ('Zubayer', 0, 600, 840), ('Kader Bhai', 0, 840, 1200), ('Kader Bhai', 1, 600, 1200),
  ('Sadia', 2, 600, 1200),  ('Zubayer', 3, 600, 900),     ('Kader Bhai', 3, 900, 1200),
  ('Sadia', 4, 600, 1020),  ('Jaya', 4, 780, 960),        ('Kader Bhai', 4, 1020, 1260),
  ('Sadia', 5, 600, 960),   ('Kader Bhai', 5, 780, 1260), ('Jaya', 5, 840, 1020),
  ('Zubayer', 6, 720, 1080), ('Jaya', 6, 840, 1020)
) as s(name, day, st, en)
join e on e.name = s.name;
```

**Exercise 4.2 – read it back.** A `join` matches rows across tables using the foreign key:

```sql
select e.name, s.day_index, s.start_min / 60.0 as start_hour, s.end_min / 60.0 as end_hour
from public.shifts s
join public.employees e on e.id = s.employee_id
order by s.day_index, s.start_min;
```

**Exercise 4.3 – totals with `group by`.** Answer: Kader Bhai 33, Sadia 23, Zubayer 15, Jaya 9.

```sql
select e.name, count(*) as shifts, sum(s.end_min - s.start_min) / 60.0 as hours
from public.shifts s
join public.employees e on e.id = s.employee_id
group by e.name
order by hours desc;
```

**Exercise 4.4 – change and remove.** Always write the `where` first. An `update` or `delete` without `where` hits every row in the table.

```sql
-- Jaya's Sunday becomes 1 PM - 5 PM
update public.shifts set start_min = 780
where day_index = 6 and employee_id = (select id from public.employees where name = 'Jaya');

-- remove Zubayer's Thursday shift
delete from public.shifts
where day_index = 3 and employee_id = (select id from public.employees where name = 'Zubayer');
```

**Exercise 4.5 – save a query as a view.** A view is a saved `select` you can query like a table. ScheduledWork's `employee_week_hours` is one.

```sql
create view public.weekly_hours as
select w.week_start, e.name, sum(s.end_min - s.start_min) / 60.0 as hours
from public.shifts s
join public.weeks w on w.id = s.week_id
join public.employees e on e.id = s.employee_id
group by w.week_start, e.name;

select * from public.weekly_hours order by hours desc;
```

**Overnight shifts.** These exercises use `end - start`, which is wrong for 10 PM – 6 AM (`360 - 1320` is negative). ScheduledWork uses a small function, `shift_minutes()`, for this; you'll write one in Part 7.

## Part 5 – Users and login

Supabase keeps logins in its own table, `auth.users`, and tells the database who is asking on every request; your job is to link your data to those users.

**Four words you need**

| Word | Meaning |
| --- | --- |
| `auth.users` | Supabase's table of accounts (email, password hash, confirmed date). Read it, never write to it directly |
| Token (JWT) | A signed "ID card" the browser receives after sign-in and sends with every request |
| `auth.uid()` | A function that returns the signed-in user's id from that token; it's `null` for guests |
| Roles | `anon` = not signed in, `authenticated` = signed in, `postgres` = you in the SQL Editor (all-powerful) |

**Keys and roles together:** the publishable key alone makes you `anon`. The publishable key plus a valid login token makes you `authenticated`, with your own `auth.uid()`. The secret key makes you all-powerful, which is why it stays out of web pages.

**Exercise 5.1 – create a user.** In `practice` → **Authentication → Users → Add user → Create new user**. Use your email and a password, and tick **Auto Confirm User**. Then run:

```sql
select id, email, created_at, email_confirmed_at from auth.users;
```

Copy your `id`; you'll paste it in the next exercises where it says `YOUR-USER-ID`.

**Exercise 5.2 – a profile for every user.** `auth.users` belongs to Supabase, so your app keeps its own facts (like the role) in a `profiles` table with the same id:

```sql
create type public.app_role as enum ('admin', 'staff');

create table public.profiles (
  id   uuid primary key references auth.users(id) on delete cascade,
  role public.app_role not null default 'staff'
);

-- give your existing user a profile, as admin
insert into public.profiles (id, role) select id, 'admin' from auth.users;
```

New users should get a profile automatically. That's a **trigger**: code that runs by itself when something happens (Part 8 goes deeper):

```sql
create function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id) values (new.id);   -- new = the row just inserted
  return new;
end $$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();
```

Test it: add a second user in the dashboard, then run `select * from public.profiles;`. The new user is there as `staff`.

**Exercise 5.3 – give every row an owner.** To know whose data a row is, each table gets an `owner_id`. `default auth.uid()` fills it in automatically from whoever is signed in, so the app never has to send it:

```sql
alter table public.employees add column owner_id uuid references auth.users(id) default auth.uid();
alter table public.weeks     add column owner_id uuid references auth.users(id) default auth.uid();
alter table public.shifts    add column owner_id uuid references auth.users(id) default auth.uid();

-- the rows you inserted in Part 4 were made in the SQL Editor (no login), so set their owner by hand
update public.employees set owner_id = 'YOUR-USER-ID' where owner_id is null;
update public.weeks     set owner_id = 'YOUR-USER-ID' where owner_id is null;
update public.shifts    set owner_id = 'YOUR-USER-ID' where owner_id is null;
```

## Part 6 – Row Level Security (RLS)

Row Level Security makes every table answer "no" by default; each **policy** is a rule that says "yes" for certain users and certain rows. It's the reason the app's key can be public.

**Two locks, both needed.** Postgres checks two separate things on every request:

| Lock | Question it answers | SQL |
| --- | --- | --- |
| Table permission (GRANT) | May this role touch this table at all? | `grant select, insert on public.shifts to authenticated;` |
| Row Level Security (POLICY) | Which rows may this user see or change? | `create policy ... using (owner_id = auth.uid())` |

With permission but no policy, a user gets zero rows. With a policy but no permission, they get `permission denied`. That second case is exactly what broke ScheduledWork's first save: newer Supabase projects don't grant table access automatically to tables made in the SQL Editor, so migration 3 added it.

**Anatomy of a policy**

```sql
create policy "owner manages own shifts"   -- a name, shown in the dashboard
  on public.shifts
  for all                                    -- select, insert, update, delete (or name just one)
  to authenticated                           -- which role it applies to
  using      (owner_id = (select auth.uid()))   -- rows you may SEE / change / delete
  with check (owner_id = (select auth.uid()));  -- what new or changed rows must look like
```

`using` filters existing rows; `with check` stops you writing a row you wouldn't be allowed to see (for example, saving a shift under someone else's `owner_id`). Writing `(select auth.uid())` instead of `auth.uid()` lets Postgres work it out once per query instead of once per row, which is faster.

**Exercise 6.1 – lock the practice tables.** Run:

```sql
alter table public.employees enable row level security;
alter table public.weeks     enable row level security;
alter table public.shifts    enable row level security;
alter table public.profiles  enable row level security;

-- door 1: permissions (guests get none)
grant select, insert, update, delete on public.employees, public.weeks, public.shifts to authenticated;
grant select on public.profiles to authenticated;
revoke all on public.employees, public.weeks, public.shifts, public.profiles from anon;

-- door 2: policies
create policy "read own profile" on public.profiles
  for select to authenticated using (id = (select auth.uid()));

create policy "owner manages own employees" on public.employees for all to authenticated
  using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy "owner manages own weeks" on public.weeks for all to authenticated
  using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy "owner manages own shifts" on public.shifts for all to authenticated
  using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
```

**Exercise 6.2 – prove it works.** The SQL Editor normally runs as the all-powerful `postgres`, so pretend to be other people. `begin … rollback` undoes everything, so nothing is changed:

```sql
begin;
  -- 1) as a guest
  set local role anon;
  select count(*) from public.shifts;           -- ERROR: permission denied (good)
rollback;

begin;
  -- 2) as you
  select set_config('request.jwt.claims', '{"sub":"YOUR-USER-ID","role":"authenticated"}', true);
  set local role authenticated;
  select count(*) from public.shifts;           -- 13: your shifts (14 minus the one deleted in 4.4)
rollback;

begin;
  -- 3) as a stranger who is signed in
  select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111","role":"authenticated"}', true);
  set local role authenticated;
  select count(*) from public.shifts;           -- 0: sees nothing
  insert into public.weeks (week_start, owner_id) values ('2027-01-04', 'YOUR-USER-ID');  -- ERROR: violates policy
rollback;
```

This is exactly how ScheduledWork's live database was tested: guest blocked, you allowed, stranger sees zero rows.

**Admin-only rules.** ScheduledWork adds `and (select public.is_admin())` to each policy so only an admin can write. `is_admin()` is a small function that looks up your role in `profiles`; you'll write functions like it in Part 7.

**Check your work** in **Advisors → Security**: it warns about any public table without RLS.

## Part 7 – Functions and transactions

A database function is a saved recipe of SQL steps with a name; Supabase lets a web page call it over the API (an "RPC", remote procedure call), and its steps run as one **transaction**: all succeed, or none do.

**Why it matters:** saving a week means deleting old shifts and inserting new ones. If the connection drops halfway through from the browser, you'd lose the week. Inside one function, either the whole save lands or nothing changes.

**Exercise 7.1 – a pure calculation (`language sql`).** This fixes the overnight problem from Part 4:

```sql
create function public.shift_minutes(p_start int, p_end int)
returns int language sql immutable set search_path = '' as $$
  select case when p_end = p_start then 0
              when p_end > p_start then p_end - p_start
              else p_end + 1440 - p_start end    -- crosses midnight
$$;

select public.shift_minutes(600, 1200);   -- 600  (10 AM - 8 PM = 10 h)
select public.shift_minutes(1320, 360);   -- 480  (10 PM - 6 AM = 8 h)
```

`immutable` tells Postgres the same inputs always give the same answer.

**Exercise 7.2 – a helper for policies (`security definer`).**

```sql
create function public.is_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles where id = auth.uid() and role = 'admin')
$$;
```

**Invoker vs definer, the most important choice for a function:**

|  | `security invoker` (default) | `security definer` |
| --- | --- | --- |
| Runs as | the person calling it | the person who created it (postgres) |
| RLS applies? | yes, the caller's rules | no, it can see everything |
| Use for | app actions like saving a week | small yes/no lookups like `is_admin()`, and triggers that write logs |
| Safety rule | none extra | always add `set search_path = ''` and write `public.` before every table name |

`set search_path = ''` stops a trick where someone creates a look-alike table in another schema and fools the function into using it. Supabase's Security Advisor warns about any function without it.

**Exercise 7.3 – a real app function (`language plpgsql`).** PL/pgSQL adds variables, `if`, and error messages:

```sql
create function public.save_week(p_week_start date, p_shifts jsonb)
returns int language plpgsql security invoker set search_path = '' as $$
declare
  v_week uuid;       -- variables are declared first
  v_count int;
begin
  if not public.is_admin() then
    raise exception 'Only an admin can save schedules';   -- stops and undoes everything
  end if;

  insert into public.weeks (week_start) values (p_week_start)
  on conflict (week_start) do nothing;                    -- create the week if it's new
  select id into v_week from public.weeks where week_start = p_week_start;

  delete from public.shifts where week_id = v_week;       -- replace the old shifts

  insert into public.shifts (week_id, employee_id, day_index, start_min, end_min)
  select v_week, (s ->> 'employee_id')::uuid, (s ->> 'day')::smallint,
         (s ->> 'start')::smallint, (s ->> 'end')::smallint
  from jsonb_array_elements(p_shifts) as s;               -- one row per item in the list

  get diagnostics v_count = row_count;
  return v_count;                                         -- how many shifts were saved
end $$;

revoke execute on function public.save_week(date, jsonb) from public, anon;
grant  execute on function public.save_week(date, jsonb) to authenticated;
```

Try it as yourself (take a real `employee_id` from `select id, name from public.employees;`):

```sql
begin;
  select set_config('request.jwt.claims', '{"sub":"YOUR-USER-ID","role":"authenticated"}', true);
  set local role authenticated;
  select public.save_week('2026-12-14', '[{"employee_id":"PASTE-AN-ID","day":0,"start":600,"end":1200}]');  -- 1
  select * from public.shifts where week_id = (select id from public.weeks where week_start = '2026-12-14');
rollback;
```

**`jsonb`** is how lists travel between the web page and the database. `->>` reads one field as text, and `::smallint` converts it to a number. ScheduledWork's real `save_week` works the same way, with more steps for employees, versions and conflicts.

## Part 8 – Triggers

A trigger is a function that Postgres runs automatically before or after a row is inserted, updated or deleted. It can't be skipped, so it's the right place for rules that must always hold.

**Inside a trigger function you get:**

| Name | Meaning |
| --- | --- |
| `new` | the row as it will be saved (insert, update) |
| `old` | the row as it was (update, delete) |
| `tg_op` | which action: `'INSERT'`, `'UPDATE'` or `'DELETE'` |
| `return new` | in a `before` trigger: save the row (possibly changed) |
| `raise exception` | refuse the change and undo everything |

**Exercise 8.1 – stamp the time of every change.**

```sql
alter table public.weeks add column updated_at timestamptz not null default now();

create function public.set_updated_at()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.updated_at := now();   -- change the row before it's saved
  return new;
end $$;

create trigger weeks_updated_at before update on public.weeks
  for each row execute function public.set_updated_at();
```

**Exercise 8.2 – lock finished weeks.** This is a small version of how ScheduledWork protects finalized schedules:

```sql
alter table public.weeks add column locked boolean not null default false;

create function public.protect_locked_shifts()
returns trigger language plpgsql set search_path = '' as $$
declare v_locked boolean;
begin
  select locked into v_locked from public.weeks
   where id = case when tg_op = 'DELETE' then old.week_id else new.week_id end;
  if v_locked then
    raise exception 'This week is locked. Unlock it before changing shifts.';
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;

create trigger shifts_protect before insert or update or delete on public.shifts
  for each row execute function public.protect_locked_shifts();

-- try it
update public.weeks set locked = true where week_start = '2026-12-07';
update public.shifts set start_min = 0;            -- ERROR: This week is locked...
update public.weeks set locked = false where week_start = '2026-12-07';
```

Notice the error appears even though you're the all-powerful `postgres`. Triggers protect data from everyone, including mistakes in your own code.

**Exercise 8.3 – an audit log nobody can edit.** The trigger writes the log with `security definer`. Users get no insert, update or delete permission on the log, so they can read it but never change it:

```sql
create table public.audit_log (
  id         bigint generated always as identity primary key,   -- 1, 2, 3, ...
  table_name text not null,
  action     text not null,
  changed_by uuid default auth.uid(),
  changed_at timestamptz not null default now(),
  details    jsonb
);
alter table public.audit_log enable row level security;
grant select on public.audit_log to authenticated;
create policy "read own log" on public.audit_log for select to authenticated
  using (changed_by = (select auth.uid()));

create function public.audit_employees()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.audit_log (table_name, action, details)
  values ('employees', lower(tg_op),
          jsonb_build_object('old', to_jsonb(old), 'new', to_jsonb(new)));
  return coalesce(new, old);
end $$;
revoke execute on function public.audit_employees() from public, anon, authenticated;

create trigger employees_audit after insert or update or delete on public.employees
  for each row execute function public.audit_employees();

-- try it
update public.employees set color = '#9b45d0' where name = 'Jaya';
select changed_at, action, details -> 'old' ->> 'color' as was, details -> 'new' ->> 'color' as now
from public.audit_log order by id desc;
```

**Rule of thumb:** use a trigger for rules that must *always* happen (timestamps, locks, logs), and a function you call for actions the user *chooses* (save, finalize).

## Part 9 – Connecting a web page

The supabase-js library turns each line of JavaScript into one API request, and the database applies all your Part 6 to 8 rules to it. This complete page signs in, lists your shifts with hours, and saves a shift through your `save_week` function.

**Exercise 9.1 – build it.**

1. In `practice` → **Project Settings → API Keys**, copy the Project URL and the publishable key.
2. On your computer, create a file `practice.html` and paste the code below, replacing the two values at the top.
3. Double-click the file to open it in your browser, sign in with the user from Exercise 5.1, and try each button.

```html
<!DOCTYPE html>
<html><head><meta charset="utf-8"><title>Practice</title></head>
<body style="font-family:system-ui;max-width:640px;margin:24px auto">
  <h1>My shifts</h1>
  <p id="who">Not signed in</p>
  <input id="email" placeholder="email"> <input id="pass" type="password" placeholder="password">
  <button id="signin">Sign in</button> <button id="signout">Sign out</button>
  <hr>
  <button id="load">Load shifts</button> <button id="save">Save a test shift (Dec 14)</button>
  <pre id="out"></pre>

  <script src="https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.119.2/dist/umd/supabase.js"></script>
  <script>
    const sb = supabase.createClient('https://YOUR-PROJECT.supabase.co', 'sb_publishable_YOUR-KEY');
    const out = t => document.getElementById('out').textContent = t;

    // 1. Auth: sign in, sign out, and react to the login state
    document.getElementById('signin').onclick = async () => {
      const { error } = await sb.auth.signInWithPassword({
        email: document.getElementById('email').value,
        password: document.getElementById('pass').value });
      if (error) out('Sign-in failed: ' + error.message);
    };
    document.getElementById('signout').onclick = () => sb.auth.signOut();
    sb.auth.onAuthStateChange((event, session) => {
      document.getElementById('who').textContent = session ? 'Signed in as ' + session.user.email : 'Not signed in';
    });

    // 2. Read: a select with a join, written like the SQL from Part 4
    document.getElementById('load').onclick = async () => {
      const { data, error } = await sb.from('shifts')
        .select('day_index, start_min, end_min, employees(name), weeks(week_start)')
        .order('day_index');
      if (error) return out('Error: ' + error.message);
      out(data.map(s => `${s.weeks.week_start} day ${s.day_index}  ${s.employees?.name ?? '?'}  ` +
                        `${s.start_min / 60}-${s.end_min / 60}`).join('\n') || 'No rows (signed in?)');
    };

    // 3. Write: call your database function (RPC) from Part 7
    document.getElementById('save').onclick = async () => {
      const { data: emps } = await sb.from('employees').select('id').limit(1);
      if (!emps?.length) return out('No employees visible (signed in?)');
      const { data, error } = await sb.rpc('save_week', {
        p_week_start: '2026-12-14',
        p_shifts: [{ employee_id: emps[0].id, day: 0, start: 600, end: 1200 }] });
      out(error ? 'Error: ' + error.message : 'Saved ' + data + ' shift(s)');
    };
  </script>
</body></html>
```

**What to notice**

| You do | What you see | Why |
| --- | --- | --- |
| Load shifts *before* signing in | "No rows" or a permission error | you're `anon`; RLS and grants say no |
| Sign in, then Load shifts | your shifts, with names and dates | you're `authenticated` with your `auth.uid()` |
| Save a test shift | "Saved 1 shift(s)" | `save_week` ran as one transaction |
| Lock Dec 14 in the SQL Editor (`update public.weeks set locked = true where week_start = '2026-12-14';`), then save again | the trigger's error message from Part 8 | the database protects it, not the page |

**The supabase-js calls you'll use most:**

| JavaScript | SQL it becomes |
| --- | --- |
| `sb.from('shifts').select('*')` | `select * from shifts` |
| `.eq('day_index', 0)` | `where day_index = 0` |
| `.order('start_min', { ascending: false })` | `order by start_min desc` |
| `.select('*, employees(name)')` | a join through the foreign key |
| `sb.from('employees').insert({ name: 'Nadia' })` | `insert into employees (name) values ('Nadia')` |
| `sb.from('employees').update({ color: '#000000' }).eq('id', x)` | `update employees set color = ... where id = x` |
| `sb.from('employees').delete().eq('id', x)` | `delete from employees where id = x` |
| `sb.rpc('save_week', { ... })` | `select save_week(...)` |

Every call returns `{ data, error }`. Always check `error` before using `data`.

## Part 10 – How ScheduledWork does it

ScheduledWork uses exactly the pieces from Parts 3 to 9, plus two ideas you haven't built yet: **versions** (so a finished week is never overwritten) and **conflict detection** (so two devices can't overwrite each other). Read the real files alongside this part: [`supabase/migrations`](https://github.com/zubayer/schedule/tree/main/supabase/migrations) and [`index.html`](https://github.com/zubayer/schedule/blob/main/index.html).

**Your practice version vs the real one**

| Practice (Parts 3–9) | ScheduledWork | What it adds |
| --- | --- | --- |
| `weeks.locked` true/false | `schedule_versions` with status `draft`, `finalized`, `revised`, `archived` | every saved version is kept forever |
| shifts belong to a week | shifts belong to a *version* of a week | old versions keep their own shifts |
| `save_week` replaces shifts | `save_week` also upserts employees and checks `updated_at` | conflict detection |
| lock trigger on shifts | `protect_versions` + `protect_shifts` triggers | only valid status changes are allowed |
| audit on employees | audit on employees and versions | finalized, archived, discarded, restored |
| owner-only policies | owner **and** `is_admin()` policies, plus read-only staff policies | room for staff logins later |

```mermaid
stateDiagram-v2
  Draft: Draft (editable, autosaves)
  Finalized: Finalized (locked, the official week)
  Archived: Archived (kept, read-only)
  Revised: Revised (editable copy)
  Discarded: Discarded (removed for good)
  [*] --> Draft
  Draft --> Finalized: Finalize
  Finalized --> Archived: newer version finalized
  Finalized --> Revised: New revision (copies the shifts)
  Revised --> Finalized: Finalize
  Draft --> Discarded: Discard
  Revised --> Discarded: Discard
```

Only a Draft or a Revised version can be edited. Finalizing a revision moves the older finalized version to Archived, so every published week stays on record.

**Versions in one sentence:** you only ever *edit* a draft; finalizing locks it, and changing a finalized week means copying it into a new version. That copy is `new_revision()`:

```sql
insert into public.schedule_versions (week_id, version_no, status, based_on, settings)
values (v_week, v_next, 'revised', v_src.id, v_src.settings) returning * into v_new;

insert into public.shifts (version_id, employee_id, day_index, start_min, end_min, position)
select v_new.id, employee_id, day_index, start_min, end_min, position
from public.shifts where version_id = v_src.id;      -- copy every shift; the original is untouched
```

Two **partial unique indexes** make sure each week has at most one editable version and one finalized version:

```sql
create unique index schedule_versions_one_open_per_week
  on public.schedule_versions (week_id) where status in ('draft', 'revised');
```

**Conflict detection, worked example (optimistic concurrency).** The app remembers when the draft was last saved and sends that time with every save:

1. Your phone loads Draft v1, last saved **04:46:30**.
2. Your laptop saves a change; the database now says **04:52:10**.
3. Your phone saves and sends "I expect 04:46:30". `save_week` compares:

```sql
elsif p_expected_updated_at is not null and v_ver.updated_at <> p_expected_updated_at then
  raise exception 'SAVE_CONFLICT: this week was changed on another device';
```

4. The phone shows **"This week was changed on another device"** and a **Load latest** button. Nothing is overwritten.

**The app side, in `index.html`:**

| Function | Job | supabase-js call |
| --- | --- | --- |
| `initCloud()` | create the client, listen for sign-in | `supabase.createClient(...)`, `sb.auth.onAuthStateChange(...)` |
| `afterSignIn()` | check admin role, offer the first upload | `sb.from('profiles').select('role')` |
| `loadWeek()` | fetch one week with its versions and shifts | `sb.from('weeks').select('..., schedule_versions(..., shifts(...))')` |
| `uploadNow()` | autosave about 1 second after an edit | `sb.rpc('save_week', {...})` |
| `finalizeWeek()`, `newRevision()` | the status bar buttons | `sb.rpc('finalize_week')`, `sb.rpc('new_revision')` |
| `loadHistory()` | the History tab | 4 selects at once, including the `employee_week_hours` view |

**Local-first.** Every edit is saved in the browser *first*, then sent to the cloud. If the cloud is unreachable, the app keeps working and retries later. That's why the app still works signed out, and why edits made offline survive a reload.

## Part 11 – Working like a professional

Professionals rarely get SQL right the first time; what makes their work reliable is a routine: write changes as files, test them somewhere safe, check them, then apply them.

**1. Migrations: every change is a numbered file.** Never change the live database by clicking around and forgetting what you did. Write each change as a `.sql` file, numbered by date, and keep it in Git:

| File | What it did |
| --- | --- |
| `20261208000000_init.sql` | all tables, policies, triggers, functions, the view |
| `20261208010000_hardening.sql` | fixes from the Advisors: search\_path, faster policies, indexes |
| `20261208020000_grant_api_access.sql` | table permissions for signed-in users |

Run in order on an empty project, they rebuild the whole database exactly. Never edit an old migration that's already applied; add a new one.

**2. Test before production.** The routine used for ScheduledWork:

1. Apply the migration to a test database (your `practice` project works).
2. Act as each kind of user, with `begin; set local role ...; rollback;` (Part 6).
3. Try to break every rule, and expect errors: guest reads, stranger writes, editing a locked week.
4. Only then apply it to the live project.

**3. Check with the Advisors** after every change (**Advisors → Security** and **Performance**). They catch missing RLS, functions without `search_path`, slow policies and missing indexes.

**4. Debugging: read the error, then look in the right place.**

| Error or symptom | Usual cause | Where to look |
| --- | --- | --- |
| `permission denied for table x` | no GRANT for that role | Part 6, door 1 |
| `new row violates row-level security policy` | the `with check` failed, for example the wrong `owner_id` | the table's policies |
| Query returns 0 rows, no error | RLS filtered everything: not signed in, or not the owner | test as that user (Part 6) |
| `function ... does not exist` | wrong argument names or types in `rpc()` | **Database → Functions** |
| `violates foreign key constraint` | pointing at a row that doesn't exist | the referenced table |
| Something odd in the app | an error the page hid | the browser's developer console, and **Logs → API / Postgres** in Supabase |

**5. Never do these**

- Put the secret / `service_role` key in a web page
- Turn RLS off to "make it work"
- Run `update` or `delete` without `where`
- Use `security definer` without `set search_path = ''`

**6. Free plan limits** ([pricing](https://supabase.com/pricing)): 500 MB database, 50,000 monthly active users, 2 active projects. A free project pauses after about a week with no activity; you get an email first, the data is kept, and you can restore it from the dashboard. Nothing in this tutorial needs a paid feature.

## Part 12 – Your 14-day practice plan

About 30 to 45 minutes a day takes you from reading queries to building and securing a small app on your own. Tick each day as you finish it.

- [ ] **Day 1** – Read Parts 1–2. Create the `practice` project and do Exercise 2.1.
- [ ] **Day 2** – Part 3: build the three tables (3.1) and break the rules (3.2). Read every error message.
- [ ] **Day 3** – Part 4: insert the real week (4.1), then joins and totals (4.2–4.3).
- [ ] **Day 4** – Part 4: update, delete and the view (4.4–4.5). Write 3 questions of your own and answer them in SQL, for example "who works on Saturday?"
- [ ] **Day 5** – Part 5: create a user, profiles and the new-user trigger (5.1–5.2).
- [ ] **Day 6** – Part 5: owners on every row (5.3). Add a second user in the dashboard and check that both have profiles.
- [ ] **Day 7** – Part 6: turn on RLS and write the policies (6.1). Review week one: redo any exercise that felt shaky.
- [ ] **Day 8** – Part 6: prove it as guest, owner and stranger (6.2). Then break it on purpose: drop one policy, see what changes, and put it back.
- [ ] **Day 9** – Part 7: `shift_minutes` and `is_admin` (7.1–7.2). Rewrite the Part 4 totals to use `shift_minutes`.
- [ ] **Day 10** – Part 7: `save_week` (7.3). Call it as yourself and as a stranger.
- [ ] **Day 11** – Part 8: `updated_at` and the lock trigger (8.1–8.2).
- [ ] **Day 12** – Part 8: the audit log (8.3). Make three changes and read them back.
- [ ] **Day 13** – Part 9: build `practice.html` and do every row of the "What to notice" table.
- [ ] **Day 14** – Part 10–11: read ScheduledWork's `20261208000000_init.sql` top to bottom and explain each block out loud. Then write your own migration file that adds a `notes text` column to `shifts`.

**Self-check: can you answer these without looking?**

1. What's the difference between a GRANT and a policy, and what happens when one is missing?
2. Why is it safe for the publishable key to be in the web page, but never the secret key?
3. In a policy, what does `using` do, and what does `with check` do?
4. When would you write `security definer`, and what must you always add with it?
5. Why does ScheduledWork save a week inside one function instead of several separate requests?
6. What stops two phones from overwriting each other's changes?
7. Why does an employee who leaves get `active = false` instead of being deleted?
8. You get 0 rows and no error. What are the two most likely reasons?

**Glossary**

| Term | Meaning |
| --- | --- |
| Schema | a folder of tables; your app's tables live in `public`, logins in `auth` |
| Primary key | the column that uniquely identifies each row (here: `id`) |
| Foreign key | a column that points at another table's primary key |
| Constraint | a rule the database enforces: `not null`, `check`, `unique`, foreign key |
| Index | a lookup structure that makes searches on a column fast |
| DDL / DML | SQL that changes structure (`create`, `alter`) / data (`insert`, `select`, `update`, `delete`) |
| Transaction | a group of steps that all succeed or all fail (`begin` … `commit` / `rollback`) |
| View | a saved `select` you query like a table |
| RLS / policy | Row Level Security / one rule saying which rows a user may see or change |
| Role | who the database thinks you are: `anon`, `authenticated`, `postgres` |
| JWT | the signed login token the browser sends with each request |
| RPC | calling a database function from the web page (`sb.rpc(...)`) |
| Trigger | a function that runs automatically on insert, update or delete |
| Migration | a numbered SQL file that changes the database in a repeatable way |
| Upsert | insert, or update if it already exists (`on conflict ... do update`) |
| Optimistic concurrency | saving with "I expect version X" and refusing if it changed meanwhile |
