-- চালান (001 লোড করার পর): psql -v ON_ERROR_STOP=1 -f 002_close_month.sql -f test_close_month.sql
\set ON_ERROR_STOP on
begin;

insert into auth.users (id, email) values
  ('11111111-1111-1111-1111-111111111111', 'manager@a.test'),
  ('22222222-2222-2222-2222-222222222222', 'outsider@x.test'),
  ('33333333-3333-3333-3333-333333333333', 'member@a.test');

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111"}', true);
select create_mess('Mess A', 'Rahim') as mess_a \gset
select set_config('app.mess_a', :'mess_a', true);
select id as rahim from members where mess_id = :'mess_a' \gset
update members set join_date = '2026-11-01' where id = :'rahim';
insert into members (mess_id, display_name, join_date) values (:'mess_a', 'Karim', '2026-11-01') returning id as karim \gset
insert into members (mess_id, display_name, join_date) values (:'mess_a', 'Jamal', '2026-11-01') returning id as jamal \gset

-- ডিসেম্বর: Rahim ৩০ meal, Karim ২০, Jamal ১০ (lunch=1)
insert into meals (mess_id, member_id, meal_date, lunch)
  select :'mess_a', :'rahim', d::date, 1 from generate_series('2026-12-01'::date, '2026-12-30', '1 day') d;
insert into meals (mess_id, member_id, meal_date, lunch)
  select :'mess_a', :'karim', d::date, 1 from generate_series('2026-12-01'::date, '2026-12-20', '1 day') d;
insert into meals (mess_id, member_id, meal_date, lunch)
  select :'mess_a', :'jamal', d::date, 1 from generate_series('2026-12-01'::date, '2026-12-10', '1 day') d;
insert into bazar (mess_id, bazar_date, item_name, amount_paisa) values (:'mess_a', '2026-12-03', 'bazar', 600000);
insert into expenses (mess_id, expense_date, category, type, amount_paisa) values (:'mess_a', '2026-12-31', 'gas+bill', 'shared', 300000);
insert into deposits (mess_id, member_id, amount_paisa, method, deposit_date) values
  (:'mess_a', :'rahim', 500000, 'cash', '2026-12-02'),
  (:'mess_a', :'karim', 300000, 'bkash', '2026-12-02'),
  (:'mess_a', :'jamal', 100000, 'nagad', '2026-12-02');

-- 1. Live হিসাব: Dart test-এর সাথে হুবহু এক (rate ৳১০০, +১০০০ / ০ / -১০০০)
select calculate_month(:'mess_a', '2026-12-15') as res \gset
select set_config('app.res', :'res', true);
do $$ declare r jsonb := current_setting('app.res')::jsonb; begin
  assert (r->'summary'->>'meal_rate_paisa')::numeric = 10000, 'T1 rate';
  assert (r->'summary'->>'meal_expense_paisa')::bigint = 600000, 'T1 meal expense';
  assert (select (m->>'balance_paisa')::bigint from jsonb_array_elements(r->'members') m where m->>'display_name'='Rahim') = 100000, 'T1 Rahim';
  assert (select (m->>'balance_paisa')::bigint from jsonb_array_elements(r->'members') m where m->>'display_name'='Karim') = 0, 'T1 Karim';
  assert (select (m->>'balance_paisa')::bigint from jsonb_array_elements(r->'members') m where m->>'display_name'='Jamal') = -100000, 'T1 Jamal';
  assert (r->'summary'->>'is_locked')::boolean = false, 'T1 open';
end $$;

-- 2. বাইরের লোক হিসাব দেখতে পারে না
select set_config('request.jwt.claims', '{"sub":"22222222-2222-2222-2222-222222222222"}', true);
do $$ declare ok boolean := false; begin
  begin perform calculate_month(current_setting('app.mess_a', true)::uuid, '2026-12-01');
  exception when others then ok := true; end;
  assert ok, 'T2 outsider must be rejected';
end $$;

-- 3. Member (user 3) join করে; close_month পারে না; show_all_balances=false হলে নিজের row-ই দেখে
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111"}', true);
select invite_code as code_a from messes where id = :'mess_a' \gset
select set_config('request.jwt.claims', '{"sub":"33333333-3333-3333-3333-333333333333"}', true);
select join_mess(:'code_a', 'Zubair') as _j \gset
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111"}', true);
update members set join_date = '2028-01-01' where user_id = '33333333-3333-3333-3333-333333333333';  -- হিসাবের বাইরে রাখতে
update messes set show_all_balances = false where id = :'mess_a';
select set_config('request.jwt.claims', '{"sub":"33333333-3333-3333-3333-333333333333"}', true);
select calculate_month(:'mess_a', '2026-12-01') as res2 \gset
select set_config('app.res2', :'res2', true);
do $$ declare ok boolean := false; begin
  assert jsonb_array_length(current_setting('app.res2')::jsonb->'members') = 0, 'T3 hidden balances';
  assert (current_setting('app.res2')::jsonb->'summary'->>'meal_rate_paisa')::numeric = 10000, 'T3 totals still visible';
  begin perform close_month(current_setting('app.mess_a')::uuid, '2026-12-01');
  exception when insufficient_privilege then ok := true; end;
  assert ok, 'T3 member must not close month';
end $$;

-- 4. Manager মাস বন্ধ করে
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111"}', true);
select close_month(:'mess_a', '2026-12-01');
do $$ declare ok boolean := false; begin
  assert (select count(*) from monthly_summary where month = '2026-12-01' and is_locked) = 4, 'T4 3 members + total';
  assert (select balance_paisa from monthly_summary where month='2026-12-01' and member_id is null) = 0, 'T4 total balance = 0';
  begin insert into meals (mess_id, member_id, meal_date, lunch)
        values (current_setting('app.mess_a')::uuid, (select id from members where display_name='Karim'), '2026-12-31', 1);
  exception when others then ok := sqlerrm like '%locked%'; end;
  assert ok, 'T4 locked month rejects writes';
  ok := false;
  begin perform close_month(current_setting('app.mess_a')::uuid, '2026-12-01');
  exception when others then ok := sqlerrm like '%already closed%'; end;
  assert ok, 'T4 double close rejected';
end $$;

-- 5. জানুয়ারি: carry forward + মাঝ মাসে leave (Jamal ১০ দিন)
update messes set show_all_balances = true where id = :'mess_a';
update members set leave_date = '2027-01-10' where id = :'jamal';
insert into expenses (mess_id, expense_date, category, type, amount_paisa) values (:'mess_a', '2027-01-15', 'rent', 'shared', 300000);
select calculate_month(:'mess_a', '2027-01-01') as jan \gset
select set_config('app.jan', :'jan', true);
do $$ declare j jsonb := current_setting('app.jan')::jsonb; begin
  assert (select (m->>'carried_forward_paisa')::bigint from jsonb_array_elements(j->'members') m where m->>'display_name'='Rahim') = 100000, 'T5 Rahim carry';
  assert (select (m->>'carried_forward_paisa')::bigint from jsonb_array_elements(j->'members') m where m->>'display_name'='Jamal') = -100000, 'T5 Jamal carry';
  assert (select sum((m->>'shared_cost_paisa')::bigint) from jsonb_array_elements(j->'members') m) = 300000, 'T5 shared sums exactly';
  assert (select (m->>'active_days')::int from jsonb_array_elements(j->'members') m where m->>'display_name'='Jamal') = 10, 'T5 Jamal 10 days';
  assert (select (m->>'shared_cost_paisa')::bigint from jsonb_array_elements(j->'members') m where m->>'display_name'='Jamal') in (41666, 41667), 'T5 Jamal prorated';
end $$;

-- 6. Reopen: lock খোলে, summary মোছে, audit-এ delete থাকে
select reopen_month(:'mess_a', '2026-12-01');
do $$ begin
  assert (select count(*) from monthly_summary where month = '2026-12-01') = 0, 'T6 summary removed';
  assert exists (select 1 from audit_logs where table_name = 'monthly_summary' and action = 'delete'), 'T6 audited';
  assert (select count(*) from audit_logs where table_name = 'monthly_summary' and action = 'insert') = 4, 'T6 close audited';
end $$;
insert into meals (mess_id, member_id, meal_date, lunch) values (:'mess_a', :'karim', '2026-12-31', 1);  -- এখন আবার লেখা যায়

select 'ALL CLOSE-MONTH TESTS PASSED' as result;
rollback;
