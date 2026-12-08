-- =====================================================================
-- ScheduledWork: migration 3 - table permissions for the app's API
-- Newer Supabase projects don't automatically let signed-in users reach
-- tables created in the SQL Editor. Without this, every save fails with
-- "permission denied". Row Level Security still decides WHICH rows each
-- login can see or change; this only opens the door for signed-in users.
-- =====================================================================
grant select, insert, update, delete
  on public.employees, public.weeks, public.schedule_versions, public.shifts to authenticated;
grant select on public.profiles, public.audit_log, public.employee_week_hours to authenticated;

-- Guests stay locked out.
revoke all on public.profiles, public.employees, public.weeks, public.schedule_versions,
              public.shifts, public.audit_log, public.employee_week_hours from anon;

-- Trigger functions are never called through the API.
revoke execute on function public.protect_shifts(), public.protect_versions(), public.set_updated_at()
  from public, anon, authenticated;
