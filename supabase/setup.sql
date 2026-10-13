-- My First Baby — full Supabase database setup.
-- Captured from the live project (ifqokpthvvjkuxxcbmei) on 2026-10-13, before letting it sleep.
--
-- To rebuild on a NEW Supabase project:
--   1. Create the project (free plan is fine).
--   2. Dashboard → SQL Editor → paste this whole file → Run.
--   3. Auth → URL Configuration → Site URL + Redirect URL = https://thebluemuzzy.github.io/my-first-baby/
--   4. Put the new project URL + publishable key in .env / .env.production, then `npm run deploy`.
-- (Data and photos are NOT in this file — they live in the private backup, see README.)

-- ─── Tables ──────────────────────────────────────────────────────────────

create table public.households (
  id          uuid primary key default gen_random_uuid(),
  name        text not null default 'Our family',
  join_code   text not null unique,
  created_by  uuid not null references auth.users(id) on delete set null,
  created_at  timestamptz not null default now(),
  due_date    date
);

create table public.household_members (
  household_id uuid not null references public.households(id) on delete cascade,
  user_id      uuid not null references auth.users(id) on delete cascade,
  role         text not null default 'member' check (role in ('owner', 'member')),
  joined_at    timestamptz not null default now(),
  primary key (household_id, user_id)
);

create table public.tasks (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households(id) on delete cascade,
  item_id      text not null,
  status       text not null default 'todo' check (status in ('todo', 'done', 'skipped')),
  notes        text,
  custom_date  date,
  updated_at   timestamptz not null default now(),
  unique (household_id, item_id)
);

create table public.events (
  id             uuid primary key default gen_random_uuid(),
  household_id   uuid not null references public.households(id) on delete cascade,
  title          text not null,
  date           date not null,
  notes          text,
  created_at     timestamptz not null default now(),
  category       text not null default 'medical'
                 check (category in ('medical', 'health', 'admin', 'prep', 'partner')),
  is_appointment boolean not null default false,
  done           boolean not null default false,
  updated_at     timestamptz not null default now()
);

create table public.photos (
  id             uuid primary key default gen_random_uuid(),
  household_id   uuid not null references public.households(id) on delete cascade,
  storage_path   text not null,
  taken_on       date,
  tag            text check (tag in ('ultrasound', 'bump', 'us', 'baby', 'document')),
  caption        text,
  linked_item_id text,
  created_at     timestamptz not null default now()
);

create index household_members_user_id_idx on public.household_members (user_id);
create index tasks_household_id_idx        on public.tasks (household_id);
create index events_household_id_idx       on public.events (household_id);
create index photos_household_id_idx       on public.photos (household_id);

-- ─── Functions ───────────────────────────────────────────────────────────

create or replace function public.is_household_member(hid uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.household_members
    where household_id = hid and user_id = auth.uid()
  );
$$;

-- 6-character join code, no look-alike letters (no I, L, O, 0, 1).
create or replace function public.gen_join_code()
returns text language plpgsql security definer set search_path = public as $$
declare
  alphabet text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  code text;
  i int;
begin
  loop
    code := '';
    for i in 1..6 loop
      code := code || substr(alphabet, 1 + floor(random() * length(alphabet))::int, 1);
    end loop;
    exit when not exists (select 1 from public.households where join_code = code);
  end loop;
  return code;
end;
$$;

create or replace function public.create_household(p_name text default 'Our family')
returns public.households language plpgsql security definer set search_path = public as $$
declare
  h public.households;
begin
  if auth.uid() is null then
    raise exception 'not authenticated';
  end if;

  insert into public.households (name, join_code, created_by)
  values (coalesce(nullif(trim(p_name), ''), 'Our family'), public.gen_join_code(), auth.uid())
  returning * into h;

  insert into public.household_members (household_id, user_id, role)
  values (h.id, auth.uid(), 'owner');

  return h;
end;
$$;

create or replace function public.join_household(p_code text)
returns public.households language plpgsql security definer set search_path = public as $$
declare
  h public.households;
begin
  if auth.uid() is null then
    raise exception 'not authenticated';
  end if;

  select * into h from public.households
  where join_code = upper(trim(p_code));

  if h.id is null then
    raise exception 'invalid join code';
  end if;

  insert into public.household_members (household_id, user_id, role)
  values (h.id, auth.uid(), 'member')
  on conflict (household_id, user_id) do nothing;

  return h;
end;
$$;

-- Only signed-in users can call these; gen_join_code is internal only.
revoke execute on function public.is_household_member(uuid) from public, anon;
revoke execute on function public.gen_join_code()           from public, anon, authenticated;
revoke execute on function public.create_household(text)    from public, anon;
revoke execute on function public.join_household(text)      from public, anon;
grant  execute on function public.is_household_member(uuid) to authenticated;
grant  execute on function public.create_household(text)    to authenticated;
grant  execute on function public.join_household(text)      to authenticated;

-- ─── Row-level security: you only see your own household ─────────────────

alter table public.households        enable row level security;
alter table public.household_members enable row level security;
alter table public.tasks             enable row level security;
alter table public.events            enable row level security;
alter table public.photos            enable row level security;

create policy households_select on public.households for select to authenticated
  using (is_household_member(id));
create policy households_insert on public.households for insert to authenticated
  with check (created_by = auth.uid());
create policy households_update on public.households for update to authenticated
  using (is_household_member(id)) with check (is_household_member(id));

create policy members_select on public.household_members for select to authenticated
  using (is_household_member(household_id));
create policy members_insert_self on public.household_members for insert to authenticated
  with check (user_id = auth.uid());
create policy members_delete_self on public.household_members for delete to authenticated
  using (user_id = auth.uid());

create policy tasks_all on public.tasks for all to authenticated
  using (is_household_member(household_id)) with check (is_household_member(household_id));
create policy events_all on public.events for all to authenticated
  using (is_household_member(household_id)) with check (is_household_member(household_id));
create policy photos_all on public.photos for all to authenticated
  using (is_household_member(household_id)) with check (is_household_member(household_id));

-- ─── Photo storage: private bucket, files at <household_id>/<uuid> ───────

insert into storage.buckets (id, name, public) values ('photos', 'photos', false);

create policy photos_household_select on storage.objects for select to authenticated
  using (bucket_id = 'photos' and is_household_member(((storage.foldername(name))[1])::uuid));
create policy photos_household_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'photos' and is_household_member(((storage.foldername(name))[1])::uuid));
create policy photos_household_update on storage.objects for update to authenticated
  using (bucket_id = 'photos' and is_household_member(((storage.foldername(name))[1])::uuid));
create policy photos_household_delete on storage.objects for delete to authenticated
  using (bucket_id = 'photos' and is_household_member(((storage.foldername(name))[1])::uuid));

-- ─── Realtime: the partner's phone gets live updates ─────────────────────

alter publication supabase_realtime add table public.households, public.tasks, public.photos;
