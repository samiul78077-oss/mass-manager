-- RLS / audit / month-lock smoke test.
-- চালান: psql -v ON_ERROR_STOP=1 -f test_rls.sql   (শেষে ROLLBACK, তাই data থাকে না)
\set ON_ERROR_STOP on
begin;

insert into auth.users (id, email) values
  ('11111111-1111-1111-1111-111111111111', 'manager@a.test'),
  ('22222222-2222-2222-2222-222222222222', 'other@b.test'),
  ('33333333-3333-3333-3333-333333333333', 'member@a.test');

-- ===== Setup: A ও B আলাদা mess বানায় =====
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111"}', true);
select create_mess('Mess A', 'Rahim') as mess_a \gset
select invite_code as code_a from messes where id = :'mess_a' \gset

select set_config('request.jwt.claims', '{"sub":"22222222-2222-2222-2222-222222222222"}', true);
select create_mess('Mess B', 'Sumon') as mess_b \gset

-- 1. Isolation: B শুধু নিজের mess দেখে
do $$ begin
  assert (select count(*) from messes) = 1, 'T1: B should see exactly 1 mess';
  assert (select name from messes) = 'Mess B', 'T1: wrong mess visible';
end $$;

-- ===== Manager A: member, meal, deposit =====
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111"}', true);
insert into members (mess_id, display_name) values (:'mess_a', 'Karim') returning id as karim \gset
insert into meals (mess_id, member_id, meal_date, lunch, dinner) values (:'mess_a', :'karim', '2026-12-05', 1, 1);
insert into deposits (mess_id, member_id, amount_paisa, method, deposit_date)
  values (:'mess_a', :'karim', 500000, 'bkash', '2026-12-05');

-- 2. B, A-র data পড়তে/লিখতে পারে না
select set_config('app.mess_a', :'mess_a', true), set_config('app.karim', :'karim', true);
select set_config('request.jwt.claims', '{"sub":"22222222-2222-2222-2222-222222222222"}', true);
do $$ declare ok boolean := false; begin
  assert (select count(*) from meals) = 0, 'T2: B must not read A meals';
  assert (select count(*) from members where mess_id = current_setting('app.mess_a')::uuid) = 0, 'T2: B must not read A members';
  begin
    insert into meals (mess_id, member_id, meal_date, lunch)
      values (current_setting('app.mess_a')::uuid, current_setting('app.karim')::uuid, '2026-12-06', 1);
  exception when others then ok := true; end;
  assert ok, 'T2: B insert into A mess must fail';
end $$;

-- 3. Plain member C: join করে, পড়তে পারে, লিখতে পারে না
select set_config('request.jwt.claims', '{"sub":"33333333-3333-3333-3333-333333333333"}', true);
select join_mess(:'code_a', 'Jamal');
do $$ declare ok boolean; begin
  assert (select count(*) from meals) = 1, 'T3: member should read meals';
  assert (select count(*) from deposits) = 1, 'T3: show_all_balances=true -> member sees deposits';
  ok := false;
  begin insert into bazar (mess_id, bazar_date, item_name, amount_paisa)
        values (current_setting('app.mess_a')::uuid, '2026-12-06', 'rice', 1000);
  exception when others then ok := true; end;
  assert ok, 'T3: member must not add bazar';
  ok := false;
  begin insert into expenses (mess_id, expense_date, category, type, amount_paisa)
        values (current_setting('app.mess_a')::uuid, '2026-12-06', 'gas', 'shared', 1000);
  exception when others then ok := true; end;
  assert ok, 'T3: member must not add expense';
  ok := false;
  begin update meals set lunch = 5; if found then null; end if;
        ok := (select lunch from meals limit 1) = 1;   -- RLS: 0 row updated
  end;
  assert ok, 'T3: member must not edit meals';
end $$;

-- 4. Manager show_all_balances=false করলে member অন্যের deposit দেখে না
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111"}', true);
update messes set show_all_balances = false where id = :'mess_a';
select set_config('request.jwt.claims', '{"sub":"33333333-3333-3333-3333-333333333333"}', true);
do $$ begin
  assert (select count(*) from deposits) = 0, 'T4: hidden balances must hide deposits';
end $$;

-- 5. Bazar person: bazar লিখতে পারে, audit দেখে না
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111"}', true);
update members set role = 'bazar' where mess_id = :'mess_a' and user_id = '33333333-3333-3333-3333-333333333333';
select set_config('request.jwt.claims', '{"sub":"33333333-3333-3333-3333-333333333333"}', true);
insert into bazar (mess_id, bazar_date, item_name, amount_paisa) values (:'mess_a', '2026-12-06', 'rice', 120000);
update bazar set amount_paisa = 125000 where item_name = 'rice';
do $$ begin
  assert (select amount_paisa from bazar where item_name = 'rice') = 125000, 'T5: bazar person edits own entry';
  assert (select count(*) from audit_logs) = 0, 'T5: bazar person must not read audit';
end $$;

-- 6. Audit log
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111"}', true);
update meals set lunch = 2 where member_id = :'karim' and meal_date = '2026-12-05';
do $$ declare ok boolean := false; begin
  assert exists (select 1 from audit_logs where table_name = 'meals' and action = 'insert'), 'T6: meal insert audited';
  assert (select (old_data->>'lunch')::numeric from audit_logs
          where table_name = 'meals' and action = 'update') = 1, 'T6: update keeps old value';
  assert (select (new_data->>'lunch')::numeric from audit_logs
          where table_name = 'meals' and action = 'update') = 2, 'T6: update keeps new value';
  assert exists (select 1 from audit_logs where table_name = 'bazar' and action = 'update'), 'T6: bazar edit audited';
  begin update audit_logs set action = 'insert'; exception when insufficient_privilege then ok := true; end;
  assert ok, 'T6: audit_logs must be immutable';
  ok := false;
  begin delete from audit_logs; exception when insufficient_privilege then ok := true; end;
  assert ok, 'T6: audit_logs must not be deletable';
end $$;

-- 7. কোনো table-এ DELETE নেই
do $$ declare ok boolean := false; begin
  begin delete from meals; exception when insufficient_privilege then ok := true; end;
  assert ok, 'T7: hard delete must be denied';
end $$;

-- 8. Cross-mess FK: A-র meal-এ B-র member বসানো যায় না
reset role;
select id as b_member from members where mess_id = :'mess_b' limit 1 \gset
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111"}', true);
select set_config('app.b_member', :'b_member', true);
do $$ declare ok boolean := false; begin
  begin insert into meals (mess_id, member_id, meal_date, lunch)
        values (current_setting('app.mess_a')::uuid, current_setting('app.b_member')::uuid, '2026-12-07', 1);
  exception when foreign_key_violation then ok := true; end;
  assert ok, 'T8: cross-mess member must be rejected by FK';
end $$;

-- 9. Month lock: ডিসেম্বর lock হলে meal/bazar/deposit বদলানো যায় না, নভেম্বর যায়
reset role;
insert into monthly_summary (mess_id, month, is_locked, closed_at)
  values (:'mess_a', '2026-12-01', true, now());
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111"}', true);
do $$ declare ok boolean; begin
  ok := false;
  begin insert into meals (mess_id, member_id, meal_date, lunch)
        values (current_setting('app.mess_a')::uuid, current_setting('app.karim')::uuid, '2026-12-08', 1);
  exception when others then ok := sqlerrm like '%locked%'; end;
  assert ok, 'T9: insert in locked month must fail';
  ok := false;
  begin update meals set lunch = 9 where meal_date = '2026-12-05';
  exception when others then ok := sqlerrm like '%locked%'; end;
  assert ok, 'T9: update in locked month must fail';
  ok := false;
  begin insert into deposits (mess_id, member_id, amount_paisa, method, deposit_date)
        values (current_setting('app.mess_a')::uuid, current_setting('app.karim')::uuid, 100, 'cash', '2026-12-09');
  exception when others then ok := sqlerrm like '%locked%'; end;
  assert ok, 'T9: deposit in locked month must fail';
  insert into meals (mess_id, member_id, meal_date, lunch)
    values (current_setting('app.mess_a')::uuid, current_setting('app.karim')::uuid, '2026-11-30', 1);
end $$;

select 'ALL TESTS PASSED' as result;
rollback;
