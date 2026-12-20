-- =====================================================================
-- Mess Manager: 001_schema.sql  (Supabase / PostgreSQL 15+)
-- সব টাকা PAISA (bigint)। Row Level Security সব table-এ চালু।
-- Write শুধু allowlist grant + RLS policy দিয়ে; delete কোথাও নেই (soft delete)।
-- =====================================================================

-- ---------- 1. TABLES ----------

create table users (
  id          uuid primary key references auth.users(id) on delete cascade,
  name        text not null default 'User',
  phone       text,
  email       text,
  language    text not null default 'bn' check (language in ('bn','en')),
  created_at  timestamptz not null default now()
);

create table messes (
  id                 uuid primary key default gen_random_uuid(),
  name               text not null,
  invite_code        text unique not null,
  created_by         uuid references users(id),
  meal_weights       jsonb not null default '{"breakfast":0.5,"lunch":1,"dinner":1}',
  meal_cutoff        jsonb,
  currency           text not null default 'BDT',
  show_all_balances  boolean not null default true,   -- member অন্যের balance দেখতে পারবে কি না
  created_at         timestamptz not null default now()
);

create table members (
  id            uuid primary key default gen_random_uuid(),
  mess_id       uuid not null references messes(id) on delete cascade,
  user_id       uuid references users(id),            -- null = app ছাড়া member (manager যোগ করেছে)
  role          text not null default 'member' check (role in ('manager','member','bazar')),
  display_name  text not null,
  phone         text,
  room_no       text,
  photo_url     text,
  join_date     date not null default current_date,
  leave_date    date,
  is_active     boolean not null default true,
  unique (mess_id, user_id),
  unique (id, mess_id),                               -- composite FK-র জন্য (cross-mess leak ঠেকায়)
  check (leave_date is null or leave_date >= join_date)
);

create table meals (
  id           uuid primary key default gen_random_uuid(),
  mess_id      uuid not null references messes(id) on delete cascade,
  member_id    uuid not null,
  meal_date    date not null,
  breakfast    numeric(4,1) not null default 0 check (breakfast >= 0),
  lunch        numeric(4,1) not null default 0 check (lunch >= 0),
  dinner       numeric(4,1) not null default 0 check (dinner >= 0),
  guest_meals  numeric(4,1) not null default 0 check (guest_meals >= 0),  -- weighted, guest সহ
  status       text not null default 'confirmed' check (status in ('requested','confirmed','off')),
  updated_by   uuid references users(id),
  updated_at   timestamptz not null default now(),
  unique (member_id, meal_date),
  foreign key (member_id, mess_id) references members(id, mess_id)
);

create table bazar (
  id            uuid primary key default gen_random_uuid(),
  mess_id       uuid not null references messes(id) on delete cascade,
  bazar_date    date not null,
  bought_by     uuid,
  item_name     text not null,
  quantity      numeric(10,2),
  unit          text,
  amount_paisa  bigint not null check (amount_paisa >= 0),
  receipt_url   text,
  created_by    uuid not null default auth.uid() references users(id),
  created_at    timestamptz not null default now(),
  is_deleted    boolean not null default false,
  foreign key (bought_by, mess_id) references members(id, mess_id)
);

create table expenses (
  id            uuid primary key default gen_random_uuid(),
  mess_id       uuid not null references messes(id) on delete cascade,
  expense_date  date not null,
  category      text not null,                         -- gas, electricity, internet, cook_salary, rent...
  type          text not null check (type in ('meal','shared')),
  split_method  text not null default 'per_day' check (split_method in ('equal','per_day','custom')),
  custom_member_ids uuid[],                            -- split_method = 'custom' হলে
  amount_paisa  bigint not null check (amount_paisa >= 0),
  note          text,
  created_by    uuid not null default auth.uid() references users(id),
  created_at    timestamptz not null default now(),
  is_deleted    boolean not null default false
);

create table deposits (
  id            uuid primary key default gen_random_uuid(),
  mess_id       uuid not null references messes(id) on delete cascade,
  member_id     uuid not null,
  amount_paisa  bigint not null check (amount_paisa > 0),
  method        text not null check (method in ('cash','bkash','nagad','bank')),
  trx_id        text,
  deposit_date  date not null,
  received_by   uuid default auth.uid() references users(id),
  note          text,
  created_at    timestamptz not null default now(),
  is_deleted    boolean not null default false,
  foreign key (member_id, mess_id) references members(id, mess_id)
);

create table monthly_summary (
  id                    uuid primary key default gen_random_uuid(),
  mess_id               uuid not null references messes(id) on delete cascade,
  month                 date not null check (month = date_trunc('month', month)::date),
  member_id             uuid,                          -- null = পুরো mess-এর total
  total_meals           numeric(10,1),
  meal_rate_paisa       numeric(14,2),
  meal_cost_paisa       bigint,
  shared_cost_paisa     bigint,
  deposit_paisa         bigint,
  balance_paisa         bigint,
  carried_forward_paisa bigint not null default 0,
  is_locked             boolean not null default false,
  closed_at             timestamptz,
  foreign key (member_id, mess_id) references members(id, mess_id)
);
create unique index monthly_summary_mess_total_uq
  on monthly_summary (mess_id, month) where member_id is null;
create unique index monthly_summary_member_uq
  on monthly_summary (mess_id, month, member_id) where member_id is not null;

create table notifications (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references users(id) on delete cascade,
  mess_id     uuid references messes(id) on delete cascade,
  type        text,
  title       text,
  body        text,
  is_read     boolean not null default false,
  created_at  timestamptz not null default now()
);

create table audit_logs (
  id          uuid primary key default gen_random_uuid(),
  mess_id     uuid,
  actor_id    uuid,
  table_name  text not null,
  record_id   uuid,
  action      text not null check (action in ('insert','update','delete')),
  old_data    jsonb,
  new_data    jsonb,
  created_at  timestamptz not null default now()
);

-- ---------- 2. INDEXES ----------
create index on members (user_id, mess_id) where is_active;       -- RLS helper-এর জন্য জরুরি
create index on members (mess_id, is_active);
create index on meals (mess_id, meal_date);
create index on bazar (mess_id, bazar_date) where not is_deleted;
create index on expenses (mess_id, expense_date, type) where not is_deleted;
create index on deposits (mess_id, member_id, deposit_date) where not is_deleted;
create index on audit_logs (mess_id, created_at desc);
create index on notifications (user_id, is_read, created_at desc);

-- ---------- 3. HELPER FUNCTIONS (RLS-এ ব্যবহৃত) ----------
create function current_member_role(p_mess uuid) returns text
language sql stable security definer set search_path = public as $$
  select role from members
  where mess_id = p_mess and user_id = auth.uid() and is_active
  limit 1
$$;

create function my_member_id(p_mess uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select id from members
  where mess_id = p_mess and user_id = auth.uid() and is_active
  limit 1
$$;

create function is_mess_member(p_mess uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select current_member_role(p_mess) is not null
$$;

create function is_manager(p_mess uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(current_member_role(p_mess) = 'manager', false)
$$;

create function can_see_all_balances(p_mess uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select case current_member_role(p_mess)
    when 'manager' then true
    when 'member'  then (select show_all_balances from messes where id = p_mess)
    else false
  end
$$;

create function is_month_locked(p_mess uuid, p_date date) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from monthly_summary
    where mess_id = p_mess
      and month = date_trunc('month', p_date)::date
      and member_id is null
      and is_locked
  )
$$;

-- ---------- 4. RPC: mess তৈরি ও join (security definer) ----------
create function new_invite_code() returns text
language plpgsql volatile as $$
declare c text;
begin
  loop
    c := upper(substr(md5(random()::text || clock_timestamp()::text), 1, 8));
    exit when not exists (select 1 from messes where invite_code = c);
  end loop;
  return c;
end $$;

create function create_mess(p_name text, p_display_name text) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if auth.uid() is null then raise exception 'not authenticated'; end if;
  insert into messes (name, invite_code, created_by)
    values (p_name, new_invite_code(), auth.uid()) returning id into v_id;
  insert into members (mess_id, user_id, role, display_name)
    values (v_id, auth.uid(), 'manager', p_display_name);
  return v_id;
end $$;

create function join_mess(p_code text, p_display_name text) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if auth.uid() is null then raise exception 'not authenticated'; end if;
  select id into v_id from messes where invite_code = upper(trim(p_code));
  if v_id is null then raise exception 'invalid invite code'; end if;
  insert into members (mess_id, user_id, role, display_name)
    values (v_id, auth.uid(), 'member', p_display_name)
  on conflict (mess_id, user_id)
    do update set is_active = true, leave_date = null;
  return v_id;
end $$;

-- নতুন signup হলে users row তৈরি
create function handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into users (id, name, phone, email)
  values (new.id, coalesce(new.raw_user_meta_data->>'name', 'User'), new.phone, new.email)
  on conflict (id) do nothing;
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function handle_new_user();

-- ---------- 5. TRIGGERS: month lock, updated_at, audit ----------
create function enforce_month_lock() returns trigger
language plpgsql security definer set search_path = public as $$
declare col text := tg_argv[0]; v_row jsonb;
begin
  if tg_op in ('INSERT','UPDATE') then
    v_row := to_jsonb(new);
    if is_month_locked((v_row->>'mess_id')::uuid, (v_row->>col)::date) then
      raise exception 'Month is locked: % cannot be changed', tg_table_name using errcode = 'P0001';
    end if;
  end if;
  if tg_op in ('UPDATE','DELETE') then
    v_row := to_jsonb(old);
    if is_month_locked((v_row->>'mess_id')::uuid, (v_row->>col)::date) then
      raise exception 'Month is locked: % cannot be changed', tg_table_name using errcode = 'P0001';
    end if;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $$;

create trigger meals_lock    before insert or update or delete on meals
  for each row execute function enforce_month_lock('meal_date');
create trigger bazar_lock    before insert or update or delete on bazar
  for each row execute function enforce_month_lock('bazar_date');
create trigger expenses_lock before insert or update or delete on expenses
  for each row execute function enforce_month_lock('expense_date');
create trigger deposits_lock before insert or update or delete on deposits
  for each row execute function enforce_month_lock('deposit_date');

create function touch_meal() returns trigger language plpgsql as $$
begin
  new.updated_by := auth.uid();
  new.updated_at := now();
  return new;
end $$;
create trigger meals_touch before insert or update on meals
  for each row execute function touch_meal();

create function log_audit() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_row jsonb;
begin
  if tg_op = 'UPDATE' and to_jsonb(old) = to_jsonb(new) then return null; end if;
  v_row := to_jsonb(case when tg_op = 'DELETE' then old else new end);
  insert into audit_logs (mess_id, actor_id, table_name, record_id, action, old_data, new_data)
  values (
    case when tg_table_name = 'messes' then (v_row->>'id')::uuid else (v_row->>'mess_id')::uuid end,
    auth.uid(),
    tg_table_name,
    (v_row->>'id')::uuid,
    lower(tg_op),
    case when tg_op <> 'INSERT' then to_jsonb(old) end,
    case when tg_op <> 'DELETE' then to_jsonb(new) end
  );
  return null;
end $$;

do $$
declare t text;
begin
  foreach t in array array['messes','members','meals','bazar','expenses','deposits','monthly_summary']
  loop
    execute format(
      'create trigger %I after insert or update or delete on %I
         for each row execute function log_audit()', t || '_audit', t);
  end loop;
end $$;

-- ---------- 6. GRANTS (allowlist: কোথাও DELETE নেই) ----------
revoke all on all tables in schema public from anon, authenticated;
revoke all on all functions in schema public from public, anon;
grant usage on schema public to authenticated;

grant select, update on users, messes, notifications to authenticated;
grant select, insert, update on members, meals, bazar, expenses, deposits to authenticated;
grant select on monthly_summary, audit_logs to authenticated;

grant execute on function
  current_member_role(uuid), my_member_id(uuid), is_mess_member(uuid), is_manager(uuid),
  can_see_all_balances(uuid), is_month_locked(uuid, date),
  create_mess(text, text), join_mess(text, text)
to authenticated;

-- ---------- 7. ROW LEVEL SECURITY ----------
alter table users           enable row level security;
alter table messes          enable row level security;
alter table members         enable row level security;
alter table meals           enable row level security;
alter table bazar           enable row level security;
alter table expenses        enable row level security;
alter table deposits        enable row level security;
alter table monthly_summary enable row level security;
alter table notifications   enable row level security;
alter table audit_logs      enable row level security;

-- users: শুধু নিজেরটা
create policy users_select on users for select to authenticated using (id = auth.uid());
create policy users_update on users for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());

-- messes: member দেখবে, manager বদলাবে (তৈরি হয় create_mess() দিয়ে)
create policy messes_select on messes for select to authenticated using (is_mess_member(id));
create policy messes_update on messes for update to authenticated
  using (is_manager(id)) with check (is_manager(id));

-- members
create policy members_select on members for select to authenticated using (is_mess_member(mess_id));
create policy members_insert on members for insert to authenticated with check (is_manager(mess_id));
create policy members_update on members for update to authenticated
  using (is_manager(mess_id)) with check (is_manager(mess_id));

-- meals: সবাই দেখবে, manager লিখবে
create policy meals_select on meals for select to authenticated using (is_mess_member(mess_id));
create policy meals_insert on meals for insert to authenticated with check (is_manager(mess_id));
create policy meals_update on meals for update to authenticated
  using (is_manager(mess_id)) with check (is_manager(mess_id));

-- bazar: manager সব, bazar person শুধু নিজের entry ২৪ ঘণ্টার মধ্যে
create policy bazar_select on bazar for select to authenticated using (is_mess_member(mess_id));
create policy bazar_insert on bazar for insert to authenticated
  with check (current_member_role(mess_id) in ('manager','bazar') and created_by = auth.uid());
create policy bazar_update on bazar for update to authenticated
  using (is_manager(mess_id)
         or (current_member_role(mess_id) = 'bazar' and created_by = auth.uid()
             and created_at > now() - interval '24 hours'))
  with check (is_manager(mess_id)
         or (current_member_role(mess_id) = 'bazar' and created_by = auth.uid()));

-- expenses: সবাই দেখবে, manager লিখবে
create policy expenses_select on expenses for select to authenticated using (is_mess_member(mess_id));
create policy expenses_insert on expenses for insert to authenticated with check (is_manager(mess_id));
create policy expenses_update on expenses for update to authenticated
  using (is_manager(mess_id)) with check (is_manager(mess_id));

-- deposits: manager সব; member নিজেরটা (বা mess setting অনুযায়ী সবারটা)
create policy deposits_select on deposits for select to authenticated
  using (is_mess_member(mess_id)
         and (can_see_all_balances(mess_id) or member_id = my_member_id(mess_id)));
create policy deposits_insert on deposits for insert to authenticated with check (is_manager(mess_id));
create policy deposits_update on deposits for update to authenticated
  using (is_manager(mess_id)) with check (is_manager(mess_id));

-- monthly_summary: শুধু পড়া যাবে (লেখা হবে পরের ধাপের close_month() function দিয়ে)
create policy summary_select on monthly_summary for select to authenticated
  using (is_mess_member(mess_id)
         and (member_id is null or can_see_all_balances(mess_id) or member_id = my_member_id(mess_id)));

-- notifications: নিজেরটা
create policy notif_select on notifications for select to authenticated using (user_id = auth.uid());
create policy notif_update on notifications for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- audit_logs: manager ও member পড়বে (bazar person নয়); কেউ লিখতে/মুছতে পারবে না
create policy audit_select on audit_logs for select to authenticated
  using (current_member_role(mess_id) in ('manager','member'));
