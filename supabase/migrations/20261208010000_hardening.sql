-- =====================================================================
-- ScheduledWork: migration 2 - security and performance tidy-up
-- Fixes what Supabase's Security and Performance Advisors flagged after
-- migration 1. Nothing here changes how the app behaves.
-- =====================================================================

-- 1. Pin search_path on the remaining functions, so a function can never be
--    tricked into using a look-alike table from another schema.
alter function public.shift_minutes(int, int) set search_path = '';
alter function public.set_updated_at()        set search_path = '';
alter function public.protect_versions()      set search_path = '';
alter function public.protect_shifts()        set search_path = '';

-- 2. Trigger-only functions should not be callable through the API.
--    (Triggers still run: Postgres checks this permission only when a
--    trigger is created, not each time it fires.)
revoke execute on function public.audit_employees() from public, anon, authenticated;
revoke execute on function public.audit_versions()  from public, anon, authenticated;
revoke execute on function public.handle_new_user() from public, anon, authenticated;

-- 3. Faster policies: wrapping auth.uid() and is_admin() in "(select ...)"
--    lets Postgres work them out ONCE per query instead of once per row.
alter policy "read own profile" on public.profiles
  using (id = (select auth.uid()));

alter policy "admin manages own employees" on public.employees
  using      (owner_id = (select auth.uid()) and (select public.is_admin()))
  with check (owner_id = (select auth.uid()) and (select public.is_admin()));

alter policy "admin manages own weeks" on public.weeks
  using      (owner_id = (select auth.uid()) and (select public.is_admin()))
  with check (owner_id = (select auth.uid()) and (select public.is_admin()));

alter policy "admin manages own versions" on public.schedule_versions
  using      (owner_id = (select auth.uid()) and (select public.is_admin()))
  with check (owner_id = (select auth.uid()) and (select public.is_admin()));

alter policy "admin manages own shifts" on public.shifts
  using      (owner_id = (select auth.uid()) and (select public.is_admin()))
  with check (owner_id = (select auth.uid()) and (select public.is_admin()));

alter policy "admin reads own audit log" on public.audit_log
  using (owner_id = (select auth.uid()) and (select public.is_admin()));

alter policy "staff read own finalized shifts" on public.shifts
  using (employee_id = (select public.my_employee_id())
         and version_id in (select public.staff_version_ids()));

alter policy "staff read own employee row" on public.employees
  using (id = (select public.my_employee_id()));

-- 4. Index every foreign key, so joins and deletes stay quick as data grows.
create index if not exists profiles_employee_id_idx       on public.profiles (employee_id);
create index if not exists versions_based_on_idx          on public.schedule_versions (based_on);
create index if not exists versions_created_by_idx        on public.schedule_versions (created_by);
create index if not exists versions_finalized_by_idx      on public.schedule_versions (finalized_by);
create index if not exists shifts_owner_id_idx            on public.shifts (owner_id);
