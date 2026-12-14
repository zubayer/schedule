# ScheduledWork database guide

> Want to build all of this yourself, step by step? Follow the hands-on course in [TUTORIAL.md](TUTORIAL.md).

This guide explains the cloud side of ScheduledWork: what each piece is, why it's built that way, and how to set it up. Each topic follows the same order: **the idea → an analogy → the real SQL → a worked example**.

The whole database lives in one file: [`supabase/migrations/20261208000000_init.sql`](../supabase/migrations/20261208000000_init.sql). Every block in that file has a plain-English comment, so you can read it alongside this guide.

---

## 1. Set it up (about 15 minutes, free plan)

1. **Create the project.** At [supabase.com](https://supabase.com), create a project named `scheduledwork` in a US region. Keep the database password somewhere safe.
2. **Create the tables.** In the project, go to **SQL Editor → New query**, paste each file in [`supabase/migrations`](../supabase/migrations) **in order** (1 → 2 → 3 → 4) and click **Run** after each. You should see "Success. No rows returned". File 3 matters on newer projects: without it, signed-in users get "permission denied". File 4 adds the private schedule links for employees.
3. **Point sign-in emails back to your sites.** Under **Authentication → URL Configuration**:
   - set **Site URL** to `https://scheduledwork.netlify.app`;
   - under **Redirect URLs**, add `https://scheduledwork.netlify.app/**` and `https://zubayer.github.io/schedule/**`.
4. **Connect the app.** Copy the **Project URL** and **anon / publishable key** from **Project Settings → API** into the top of `index.html`:
   ```js
   const SUPABASE_URL='https://xxxx.supabase.co';
   const SUPABASE_ANON_KEY='sb_publishable_...';   // or the legacy anon key 'eyJ...'
   ```
   The anon key is meant to be public. It only lets someone *ask*; Row Level Security (section 5) decides what they get. **Never** put the `service_role` / secret key in the app.
5. **Create your account.** Open the app, tap the sync button (top right of Schedule), then **Create account**, and confirm the email.
6. **Make yourself admin, once.** Run this in the SQL Editor:
   ```sql
   update public.profiles set role = 'admin'
   where id = (select id from auth.users where email = 'you@example.com');
   ```
7. **Close the door behind you.** Under **Authentication → Sign In / Providers**, turn off **Allow new users to sign up**. No one else can create an account now. Even if they could, new accounts start as `staff` with no data.
8. **Google login (optional).** Under **Authentication → Sign In / Providers → Google**, add a Google OAuth client ID and secret from Google Cloud Console. The **Continue with Google** button works once it's enabled.

**Free plan limits** ([pricing](https://supabase.com/pricing)): 500 MB database, 50,000 monthly active users, 2 active projects. A year of weekly schedules takes well under 1 MB. A free project **pauses after a week with no activity** ([details](https://supabase.com/kb/faqs/platform/free-project-pausing)). You get an email first, and opening the dashboard or using the app counts as activity. Pausing keeps your data.

---

## 2. The big picture

**Idea.** The app still saves everything in your browser, exactly as before. When you're signed in, it *also* copies each week to a PostgreSQL database in the cloud. That copy is what lets you use any device, keep history, and lock finalized weeks.

**Analogy.** Think of a filing cabinet:
- `employees`: a card for each person.
- `weeks`: a folder per Monday.
- `schedule_versions`: inside each folder, numbered drafts of the schedule. Some are stamped **FINAL**.
- `shifts`: the lines written on each draft.
- `audit_log`: a logbook by the door that records who did what, and when.
- `profiles`: the badge at the door that says whether you're the owner (`admin`) or `staff`.

```mermaid
erDiagram
  AUTH_USERS ||--|| PROFILES : "has a"
  AUTH_USERS ||--o{ EMPLOYEES : owns
  AUTH_USERS ||--o{ WEEKS : owns
  WEEKS ||--o{ SCHEDULE_VERSIONS : "has versions"
  SCHEDULE_VERSIONS ||--o{ SHIFTS : contains
  EMPLOYEES ||--o{ SHIFTS : works
  SCHEDULE_VERSIONS |o--o{ SCHEDULE_VERSIONS : "based_on"
  PROFILES }o--o| EMPLOYEES : "staff link (later)"
```

**Relational** means each fact is stored once and linked by ids. A shift doesn't store "Salma"; it stores Salma's `employee_id`. Renaming Salma therefore updates every week at once, and the database can refuse to delete someone who still has shifts.

---

## 3. The tables

| Table | One row per… | Key columns | Rules the database enforces |
|---|---|---|---|
| `profiles` | login | `role` (`admin` / `staff`), `employee_id` | created automatically at sign-up; starts as `staff` |
| `employees` | person | `client_id`, `name`, `color`, `active` | unique `(owner_id, client_id)`, so syncing can't duplicate people; colour must be `#rrggbb` |
| `weeks` | Monday | `week_start` | must be a Monday; unique per owner |
| `schedule_versions` | saved version | `version_no`, `status`, `based_on`, `settings` | at most **one** editable and **one** finalized version per week |
| `shifts` | shift | `day_index` (0 = Mon), `start_min`, `end_min` | day 0–6, minutes 0–1439; `end ≤ start` means it ends the next day |
| `audit_log` | event | `action`, `changed_by`, `changed_at` | written only by triggers; you can read it but never edit it |

**Why minutes after midnight?** Whole numbers are easy to compare and add up. 10 AM is `600` and 8 PM is `1200`, so the shift length is `1200 − 600 = 600` minutes, or 10 hours. The helper `shift_minutes()` handles overnight shifts too: 10 PM (`1320`) to 6 AM (`360`) is `360 + 1440 − 1320 = 480` minutes, or 8 hours.

**Why `client_id`?** The app gives each employee an id inside the browser (like `e_mf3k2a9x1`). The database stores that id next to its own `uuid`. Every sync then matches "this browser's employee" to "that database row" without creating duplicates.

**Why `active` instead of deleting?** If Ahmed leaves, his old finalized weeks must still show his name. Removing him in the app sets `active = false`, and history keeps him.

---

## 4. Version control (Draft → Finalized → Revised → Archived)

```mermaid
stateDiagram-v2
  [*] --> draft: first edit of a week
  draft --> finalized: Finalize
  finalized --> archived: a newer version is finalized
  finalized --> revised: New revision (makes a COPY)
  revised --> finalized: Finalize
  revised --> [*]: Discard
  draft --> [*]: Discard
```

| Status | Meaning | Editable? |
|---|---|---|
| `draft` | being planned, never finalized | yes, saved automatically |
| `finalized` | the official schedule for that week | **no**, locked by the database |
| `revised` | an editable copy made from a finalized version | yes |
| `archived` | an older finalized version, replaced by a newer one | **no**, kept forever |

**Worked example**, week of Dec 7:

1. You plan the week, and the app autosaves **Draft v1**.
2. You tap **Finalize**, and v1 becomes **Finalized v1**. The planner locks.
3. Maria swaps a day, so you tap **New revision**. The database copies v1's shifts into **Revision v2**; v1 is untouched.
4. You edit and finalize v2. Now v2 is **Finalized** and v1 becomes **Archived**.
5. In History you open v1 and tap **Restore as new revision**. You get **Revision v3**, noted "Restored from v1". Nothing old was overwritten.

**"Only one editable version per week"** is a *partial unique index*, a rule that applies only to some rows:

```sql
create unique index schedule_versions_one_open_per_week
  on public.schedule_versions (week_id) where status in ('draft', 'revised');
```

Two devices therefore can't each start their own draft of the same week.

---

## 5. Security: Row Level Security (RLS)

**Idea.** Every table answers "no" by default. A *policy* is a rule saying when it may answer "yes".

**Analogy.** A bank vault where each box opens only for its owner's key. The anon key gets you into the lobby, not into a box.

**Real SQL**, the admin policy on shifts:

```sql
create policy "admin manages own shifts" on public.shifts
  for all to authenticated
  using      (owner_id = auth.uid() and public.is_admin())   -- which rows you can see/change
  with check (owner_id = auth.uid() and public.is_admin());  -- which rows you can write
```

- `auth.uid()` is the id of whoever is signed in, taken from their login token.
- `is_admin()` checks `profiles.role = 'admin'`.

| Who | What they can do |
|---|---|
| Guest (not signed in, role `anon`) | nothing; table permissions are also revoked as a second lock |
| Signed in, `staff`, not linked | nothing |
| You (`admin`) | create, read, update and delete your own rows; read your audit log |
| Staff linked to an employee (later) | read **only their own shifts** in **finalized** weeks |

**Turning on staff access later.** Let a staff member sign up, then link their login to their employee row:

```sql
update public.profiles
set employee_id = (select id from public.employees where name = 'Salma')
where id = (select id from auth.users where email = 'salma@example.com');
```

The policies for this already exist and were tested. A linked staff login saw exactly one shift: their own, in the finalized week.

**Why are some functions `security definer`?** A policy on `shifts` that checks `schedule_versions`, whose own policy checks `shifts`, would loop forever. Small helper functions (`staff_version_ids()`, `is_admin()`) run with the owner's rights, but only to answer yes or no, and they use `set search_path = ''` as Supabase recommends.

---

## 6. Protection inside the database (triggers)

**Idea.** A *trigger* is code Postgres runs automatically on every insert, update or delete. The app hides buttons on locked weeks, but the real lock is the trigger. Even a direct API call can't change a finalized week.

| Trigger | What it does |
|---|---|
| `versions_protect` | blocks editing or deleting `finalized` / `archived` versions, and allows only valid status moves |
| `shifts_protect` | blocks adding, changing or removing shifts inside finalized or archived versions |
| `versions_audit`, `employees_audit` | write audit entries: created, finalized, archived, discarded, added, renamed, removed |
| `set_updated_at` | stamps `updated_at` on every change (used for conflict detection) |
| `on_auth_user_created` | creates a `profiles` row for each new login |

**What it looks like when something tries to edit a finalized week** (from the tests):

```
ERROR:  Shifts in a finalized version cannot be changed. Create a new revision.
```

---

## 7. How the app talks to the database (API)

Supabase turns every table into a web API. The app uses the `supabase-js` library, so each call reads almost like English:

| App action | supabase-js call | SQL that runs |
|---|---|---|
| Read: list your employees | `sb.from('employees').select('*').order('created_at')` | `select * from employees order by created_at` (RLS adds `where owner_id = you`) |
| Read: load a week with its versions and shifts | `sb.from('weeks').select('id, week_start, schedule_versions(*, shifts(*))').eq('week_start','2026-12-07').maybeSingle()` | a join across 3 tables |
| Create/Update: save a draft | `sb.rpc('save_week', {...})` | the `save_week()` function |
| Update: finalize | `sb.rpc('finalize_week', {p_week_start})` | `finalize_week()` |
| Create: new revision / restore | `sb.rpc('new_revision', {p_week_start, p_from_version})` | `new_revision()` |
| Delete: discard draft | `sb.rpc('discard_draft', {p_week_start})` | `discard_draft()` |
| Update: remove employee | `sb.rpc('remove_employee', {p_client_id})` | sets `active = false` |
| Read: hours per person | `sb.from('employee_week_hours').select('*')` | the analytics view |

**Why functions (RPC) for writes?** Saving a week touches three tables: employees, the version, and the shifts. Inside a function it all happens in **one transaction**, so either everything saves or nothing does. You never get half a week.

**What `save_week` receives:**

```json
{
  "p_week_start": "2026-12-07",
  "p_employees": [{"client_id": "e_mf3k", "name": "Salma", "color": "#0a6cf0"}],
  "p_shifts": [{"emp": "e_mf3k", "day": 0, "start": 600, "end": 1200}],
  "p_settings": {"greet": true, "total": true, "off": true, "dates": false, "note": "Please reply to confirm."},
  "p_expected_updated_at": "2026-12-07T20:09:12.481Z"
}
```

---

## 8. Sync across devices, and preventing overwrites

**Idea: optimistic concurrency.** The app remembers when the draft was last saved (`updated_at`). It sends that time with each save. If the database's draft has a different time, someone else saved in between, so the save is refused instead of overwriting their work.

**Worked example:**

1. Your phone loads Draft v1, last saved at **8:09:12**.
2. Your laptop edits and saves. The database now says **8:10:05**.
3. Your phone saves and sends "I expect 8:09:12". The database replies `SAVE_CONFLICT`.
4. The phone shows *"This week was changed on another device"* and a **Load latest** button. Nothing is lost: the phone's version is also kept on the device as a backup.

Other sync rules:
- **Autosave** runs about 1 second after you stop editing. Just looking at another week never creates records.
- **Coming back to the tab** refreshes the week from the cloud, so a change on your laptop shows up on your phone.
- **Offline:** everything still works and is saved on the device. The sync button shows "Offline · saved here", and the app retries when the connection returns.

---

## 9. Local data and the first-time migration

- The browser copy (`localStorage`) is never removed. It's what you see when you're signed out or offline.
- **First sign-in, empty cloud:** the app asks *"Upload this device's schedule?"*. **Upload** sends your employees and the current week as Draft v1.
- **First sign-in, cloud already has data:** the cloud wins, and this device's previous copy is saved as a backup. **Sync → Restore this device's pre-sync copy** brings it back.
- **"Load sample week"** is hidden while you're signed in, so sample names can't mix with real ones.

---

## 10. Analytics: queries to try in the SQL Editor

The view `employee_week_hours` adds up hours per person per **finalized** week. It uses `security_invoker = on`, so it obeys the same RLS rules as the tables.

```sql
-- Hours per person, most recent weeks first
select week_start, name, shift_count, hours, days
from public.employee_week_hours
order by week_start desc, hours desc;

-- Total and average weekly hours per person
select name, count(*) as weeks, sum(hours) as total_hours, round(avg(hours), 1) as avg_per_week
from public.employee_week_hours
group by name
order by total_hours desc;

-- The full history of one week, oldest first
select v.version_no, v.status, v.created_at, v.finalized_at, v.note
from public.schedule_versions v
join public.weeks w on w.id = v.week_id
where w.week_start = '2026-12-07'
order by v.version_no;

-- Recent activity
select changed_at, action, week_start from public.audit_log order by id desc limit 20;
```

The SQL Editor runs as the database owner, so it sees every row. The app always runs as you, with RLS applied.

---

## 11. What's next (one step at a time, all on the free plan)

1. **Staff view.** A read-only page where a linked staff member sees their own published week (the policies already exist).
2. **More analytics.** Overtime flags (for example, over 40 hours a week), coverage per hour across finalized weeks, and labour hours per month.
3. **Scheduled automation** with the `pg_cron` extension. For example: archive drafts older than 8 weeks every Sunday night, or build a weekly summary table. This will only be added after checking it's included in the free plan, and with your approval.

---

## 12. Troubleshooting

| You see | Meaning | Fix |
|---|---|---|
| Sync button says **Local only** | `SUPABASE_URL` / `SUPABASE_ANON_KEY` are empty | step 4 of setup |
| **Not an admin** | your profile role is `staff` | step 6 of setup, then reload |
| **Changed elsewhere** | another device saved first | tap **Load latest** |
| **Offline · saved here** | no connection | nothing to do; it retries automatically |
| Confirmation email link opens the wrong site | redirect URLs aren't set | step 3 of setup |
| Project paused | no activity for a week | open the Supabase dashboard and restore it |
| "permission denied for table …" | migration 3 wasn't run | run `20261208020000_grant_api_access.sql` |
| Messages have no "See your schedule" link | migration 4 wasn't run, or you're signed out | run `20261208030000_share_links.sql`, then sign in |

## How this was tested

The migration was run on PostgreSQL 16 with a small stand-in for Supabase's `auth` schema, then checked with:

- **SQL tests:** guests blocked; drafts saved without duplicates; stale saves rejected; non-Mondays and bad day numbers refused; finalized versions can't be edited or deleted even directly; revisions copy; re-finalizing archives the old version; restore and discard work; the hours view counts finalized weeks only; removed employees stay in history; the audit log can't be edited; other accounts see nothing; a linked staff login sees only their own finalized shift.
- **App tests:** the real app was driven in a phone-size browser against that database. It covered sign-in, migration, autosave, finalize and lock, revision, history, compare, restore, calendar, people, conflict detection, discard, week browsing, removing an employee, and sign-out. All 37 checks passed.


## Private schedule links (migration 4)

Each employee gets one permanent link like `https://scheduledwork.netlify.app/?s=3f9c1e0a…` (32 random hex characters, 122 random bits, so it can't be guessed). It is added to the end of their message in the Messages tab.

- **What the link shows:** one calendar week (Monday–Sunday) of that person's *finalized* schedule: the week containing today, except on Sunday, when it shows next week as soon as next week is finalized. Drafts, revisions in progress, other people and empty weeks are never shown. (The database sends last week to five weeks ahead; the page picks the one week. The full rule is in [CLAUDE.md](../CLAUDE.md).)
- **How it's protected:** guests have no access to any table. They can call one function, `get_shared_schedule(code)`, which returns nothing unless the code matches a link that is still on. Supabase's Security Advisor lists this function as "callable without signing in"; that is intended.
- **If a link leaks:** tap **New link** under that person's message. The old link stops working at once; send them the new one.
- **Table:** `share_links (employee_id, token, created_at, revoked_at)`. Admins can read their own links; links are created and turned off only by `ensure_share_links()` and `reset_share_link(client_id)`.
