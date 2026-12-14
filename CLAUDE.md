# ScheduledWork – rules to keep

## Which week the employee link shows (do not change without the owner's OK)

A week is always a calendar week, **Monday to Sunday**, named by its dates (e.g. "Dec 14 – 20, 2026").
The employee page (`?s=<code>`) shows exactly ONE week, chosen by the employee's own clock:

| Day | Shows |
|---|---|
| Monday – Saturday | the Monday–Sunday week that contains today ("This week") |
| Sunday, next week finalized | next week, Monday–Sunday ("Starts tomorrow"), plus a "Today (Sun, …): you work …" line if they work that Sunday |
| Sunday, next week not finalized yet | this week (the one ending today) |

- Only finalized versions are ever shown; drafts and open revisions never are.
- The page re-checks just after every midnight and when it becomes visible again.
- Why Sunday switches: the owner sends next week's schedule on Sunday, so on Sunday "the week" means the one starting tomorrow.
- Code: `renderShare()` in `index.html`. Test with a fake clock (Playwright `page.clock`): Sun night with/without next week finalized, a weekday, Sat 23:30 → Sun 00:30 with the page left open.

## Working conventions
- Every change goes on a branch with a pull request; the owner merges.
- Never put the Supabase secret / service_role key in the app; only the publishable key.
- Free plan only; no paid Supabase features without the owner's approval.
- Database changes are numbered files in `supabase/migrations`; never edit one that's already applied.
