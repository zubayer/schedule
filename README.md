# schedule

Weekly Schedule Builder for any employee shifts.

A single-file web app (`index.html`) for planning a Monday–Sunday shift schedule and sending each employee their hours.

## Features

- **Team**: add, rename or remove employees. Each person gets a colour and an initials badge.
- **Week board**: add shifts to each day, pick the employee and start/end time from dropdowns (15-minute steps). Copy a day to the next day, clear a day, undo any change (Ctrl/⌘+Z).
- **Warnings**: unassigned shifts, double-booked employees, zero-length shifts. Overnight shifts are marked "(next day)".
- **Hours map**: week-at-a-glance chart of who works when, a staff-on-duty heat grid with the busiest hour, and hours per employee by day.
- **Messages**: a ready-to-send message for each employee, with a Copy button and Copy all:

  ```
  Hi John,
  Schedule from December 7 - December 13, 2026:
  Monday - 10 AM - 4 PM
  Tuesday - 12 PM - 6 PM

  Total: 30 hrs
  Days off: Wednesday, Saturday
  ```

  Greeting, dates, total hours, days off and a private schedule link can each be switched on or off, and the closing line is editable.
- **Private schedule link per employee** (cloud): each message can end with a secret, unguessable link where that person sees only their own finalized weeks as a Monday–Sunday grid. Links can be replaced anytime with **New link**.
- **Phone-first layout**: bottom tab bar (Schedule, Hours map, Messages, History) on phones; two columns on desktop. Light and dark mode.
- **Cloud save and history (optional, Supabase)**: sign in to autosave each week to a PostgreSQL database, finalize weeks into locked versions, make revisions, compare and restore versions, and browse History (week list, month calendar, per-employee hours, CSV export). Works offline and signed-out from the browser as before. Setup and a beginner-friendly explanation are in [docs/DATABASE.md](docs/DATABASE.md), and a hands-on, 12-part course for building it yourself is in [docs/TUTORIAL.md](docs/TUTORIAL.md); the database is defined in [supabase/migrations](supabase/migrations).

## Use it

Open `index.html` in any browser. No build step or server needed. The schedule is saved in the browser's local storage.

To host it, enable GitHub Pages for this repository (Settings → Pages → Deploy from branch → `main` / root).
