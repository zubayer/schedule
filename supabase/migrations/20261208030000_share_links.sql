-- =====================================================================
-- ScheduledWork: migration 4 - private schedule links for employees
--
-- Each employee gets ONE permanent secret link, for example
--   https://scheduledwork.netlify.app/?s=3f9c1e0a7b2d4c6e8a1b3d5f7c9e0a2b
-- The code is 32 random hex characters (122 random bits), so links cannot
-- be guessed. Opening a link shows only that employee's FINALIZED shifts.
-- Guests never read any table: they can call get_shared_schedule() only,
-- and it returns nothing unless the code matches a link that is still on.
-- =====================================================================

create table public.share_links (
  id          uuid primary key default gen_random_uuid(),
  owner_id    uuid not null default auth.uid() references auth.users(id) on delete cascade,
  employee_id uuid not null references public.employees(id) on delete cascade,
  token       text not null unique check (token ~ '^[0-9a-f]{32}$'),
  created_at  timestamptz not null default now(),
  revoked_at  timestamptz
);
-- at most one link that is still on, per employee
create unique index share_links_one_active on public.share_links (employee_id) where revoked_at is null;
create index share_links_owner_idx on public.share_links (owner_id);

alter table public.share_links enable row level security;
create policy "admin manages own share links" on public.share_links
  for all to authenticated
  using      (owner_id = (select auth.uid()) and (select public.is_admin()))
  with check (owner_id = (select auth.uid()) and (select public.is_admin()));
revoke all on public.share_links from anon, authenticated;
grant select on public.share_links to authenticated;   -- writes only through the functions below

-- Admin: make sure every active employee has a link; returns them all.
create function public.ensure_share_links()
returns table (employee_id uuid, client_id text, token text)
-- security definer: users have no write access to share_links, so only these
-- two functions can create or turn off links. Both check is_admin() and only
-- ever touch rows where owner_id = auth.uid().
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then
    raise exception 'Only an admin can create schedule links';
  end if;
  insert into public.share_links (owner_id, employee_id, token)
  select auth.uid(), e.id, replace(gen_random_uuid()::text, '-', '')   -- random v4 UUID without dashes: 122 random bits
    from public.employees e
   where e.owner_id = auth.uid() and e.active
     and not exists (select 1 from public.share_links l
                      where l.employee_id = e.id and l.revoked_at is null);
  return query
    select l.employee_id, e.client_id, l.token
      from public.share_links l
      join public.employees e on e.id = l.employee_id
     where l.owner_id = auth.uid() and l.revoked_at is null and e.active;
end $$;

-- Admin: turn off an employee's link and give them a new one.
create function public.reset_share_link(p_client_id text)
returns text
language plpgsql security definer set search_path = '' as $$
declare v_emp uuid; v_token text;
begin
  if not public.is_admin() then
    raise exception 'Only an admin can reset schedule links';
  end if;
  select id into v_emp from public.employees where owner_id = auth.uid() and client_id = p_client_id;
  if v_emp is null then raise exception 'Employee not found'; end if;
  update public.share_links set revoked_at = now() where employee_id = v_emp and revoked_at is null;
  v_token := replace(gen_random_uuid()::text, '-', '');
  insert into public.share_links (owner_id, employee_id, token) values (auth.uid(), v_emp, v_token);
  return v_token;
end $$;

-- Anyone with the link: that one employee's finalized weeks, from last week on.
-- security definer so guests can read through it without any table access;
-- it returns only this employee's own shifts, and null for a bad or old code.
create function public.get_shared_schedule(p_token text)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_link public.share_links; v_emp public.employees;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{32}$' then return null; end if;
  select * into v_link from public.share_links where token = p_token and revoked_at is null;
  if not found then return null; end if;
  select * into v_emp from public.employees where id = v_link.employee_id and active;
  if not found then return null; end if;

  return jsonb_build_object(
    'name',  v_emp.name,
    'color', v_emp.color,
    'weeks', coalesce((
      select jsonb_agg(jsonb_build_object(
               'week_start',   w.week_start,
               'version_no',   v.version_no,
               'finalized_at', v.finalized_at,
               'shifts', coalesce((
                  select jsonb_agg(jsonb_build_object('day', s.day_index, 'start', s.start_min, 'end', s.end_min)
                                   order by s.day_index, s.start_min)
                    from public.shifts s
                   where s.version_id = v.id and s.employee_id = v_emp.id), '[]'::jsonb))
             order by w.week_start)
        from public.weeks w
        join public.schedule_versions v on v.week_id = w.id and v.status = 'finalized'
       where w.owner_id = v_link.owner_id
         and w.week_start >= current_date - 13
         and w.week_start <= current_date + 35
         and exists (select 1 from public.shifts x where x.version_id = v.id)   -- skip empty weeks
      ), '[]'::jsonb));
end $$;

revoke execute on function public.ensure_share_links()      from public, anon;
revoke execute on function public.reset_share_link(text)     from public, anon;
revoke execute on function public.get_shared_schedule(text)  from public;
grant  execute on function public.ensure_share_links()       to authenticated;
grant  execute on function public.reset_share_link(text)     to authenticated;
grant  execute on function public.get_shared_schedule(text)  to anon, authenticated;
