-- =====================================================================
-- Mess Manager: 002_close_month.sql
-- Server-side calculation engine (Dart mess_calc-এর সাথে একই নিয়ম)
--   allocate_paisa()  : largest-remainder, যোগফল সবসময় মোটের সমান
--   calculate_month() : live হিসাব (মাস খোলা/বন্ধ দুই অবস্থাতেই)
--   close_month()     : হিসাব freeze + month lock (শুধু manager)
--   reopen_month()    : lock খোলা (শুধু manager, পরের মাস বন্ধ থাকলে নয়)
-- balance_paisa = deposit + carried_forward - (meal_cost + shared_cost)
-- পরের মাসের carried_forward = আগের (বন্ধ) মাসের balance_paisa
-- =====================================================================

create function allocate_paisa(p_total bigint, p_ids uuid[], p_weights bigint[])
returns table (out_id uuid, out_amount bigint)
language plpgsql immutable set search_path = public as $$
declare v_sum bigint;
begin
  select coalesce(sum(x), 0) into v_sum from unnest(p_weights) x;
  if v_sum <= 0 or p_total <= 0 then
    return query select i, 0::bigint from unnest(p_ids) i;
    return;
  end if;
  return query
  with base as (
    select t.i as bid, (p_total * t.w) / v_sum as q, (p_total * t.w) % v_sum as r
    from unnest(p_ids, p_weights) as t(i, w)
  ), ranked as (
    select bid, q, row_number() over (order by r desc, bid) as rn from base
  )
  select bid, q + case when rn <= (p_total - (select sum(q) from base)) then 1 else 0 end
  from ranked;
end $$;

create function calculate_month(p_mess uuid, p_month date) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  m     date := date_trunc('month', p_month)::date;
  mend  date := (date_trunc('month', p_month) + interval '1 month - 1 day')::date;
  w_b numeric; w_l numeric; w_d numeric;
  v_ids uuid[]; v_names text[]; v_days bigint[]; v_meals bigint[]; v_dep bigint[]; v_carry bigint[];
  v_mc bigint[]; v_sh bigint[]; w bigint[];
  n int; i int; ex record; a record;
  v_meal_exp bigint; v_shared_total bigint := 0; v_total_meals bigint;
  v_warn jsonb := '[]'::jsonb; v_members jsonb := '[]'::jsonb;
  v_see_all boolean; v_me uuid; v_rate numeric;
begin
  if not is_mess_member(p_mess) then
    raise exception 'not a member of this mess' using errcode = '42501';
  end if;

  select coalesce((meal_weights->>'breakfast')::numeric, 0.5),
         coalesce((meal_weights->>'lunch')::numeric, 1),
         coalesce((meal_weights->>'dinner')::numeric, 1)
    into w_b, w_l, w_d from messes where id = p_mess;

  select array_agg(x.id order by x.id), array_agg(x.display_name order by x.id),
         array_agg(x.days order by x.id), array_agg(x.meals order by x.id),
         array_agg(x.dep order by x.id), array_agg(x.carry order by x.id)
    into v_ids, v_names, v_days, v_meals, v_dep, v_carry
  from (
    select mb.id, mb.display_name,
      (least(coalesce(mb.leave_date, mend), mend) - greatest(mb.join_date, m) + 1)::bigint as days,
      coalesce((select sum(round((ml.breakfast * w_b + ml.lunch * w_l + ml.dinner * w_d + ml.guest_meals) * 1000))
                from meals ml
                where ml.member_id = mb.id and ml.meal_date between m and mend
                  and ml.status = 'confirmed'), 0)::bigint as meals,
      coalesce((select sum(d.amount_paisa) from deposits d
                where d.member_id = mb.id and not d.is_deleted
                  and d.deposit_date between m and mend), 0)::bigint as dep,
      coalesce((select s.balance_paisa from monthly_summary s
                where s.member_id = mb.id and s.is_locked
                  and s.month = (m - interval '1 month')::date), 0)::bigint as carry
    from members mb
    where mb.mess_id = p_mess and mb.join_date <= mend
      and (mb.leave_date is null or mb.leave_date >= m)
  ) x;

  n := coalesce(array_length(v_ids, 1), 0);

  select coalesce((select sum(amount_paisa) from bazar
                   where mess_id = p_mess and not is_deleted and bazar_date between m and mend), 0)
       + coalesce((select sum(amount_paisa) from expenses
                   where mess_id = p_mess and not is_deleted and type = 'meal'
                     and expense_date between m and mend), 0)
    into v_meal_exp;

  if n > 0 then
    v_mc := array_fill(0::bigint, array[n]);
    v_sh := array_fill(0::bigint, array[n]);
    select sum(x) into v_total_meals from unnest(v_meals) x;

    -- meal cost
    if v_total_meals > 0 then
      for a in select * from allocate_paisa(v_meal_exp, v_ids, v_meals) loop
        v_mc[array_position(v_ids, a.out_id)] := a.out_amount;
      end loop;
    elsif v_meal_exp > 0 then
      v_warn := v_warn || to_jsonb('zero_meals_with_expense: meal expense split by active days'::text);
      for a in select * from allocate_paisa(v_meal_exp, v_ids, v_days) loop
        v_mc[array_position(v_ids, a.out_id)] := a.out_amount;
      end loop;
    end if;

    -- shared expenses: প্রতিটি আলাদা method-এ
    for ex in select amount_paisa, split_method, custom_member_ids from expenses
              where mess_id = p_mess and not is_deleted and type = 'shared'
                and expense_date between m and mend loop
      v_shared_total := v_shared_total + ex.amount_paisa;
      w := array_fill(0::bigint, array[n]);
      for i in 1..n loop
        w[i] := case ex.split_method
          when 'equal'   then 1
          when 'per_day' then v_days[i]
          else case when v_ids[i] = any (coalesce(ex.custom_member_ids, '{}'::uuid[])) then 1 else 0 end
        end;
      end loop;
      if (select sum(x) from unnest(w) x) = 0 then
        v_warn := v_warn || to_jsonb('no_eligible_members: expense split equally among all'::text);
        w := array_fill(1::bigint, array[n]);
      end if;
      for a in select * from allocate_paisa(ex.amount_paisa, v_ids, w) loop
        v_sh[array_position(v_ids, a.out_id)] := v_sh[array_position(v_ids, a.out_id)] + a.out_amount;
      end loop;
    end loop;
  else
    v_total_meals := 0;
  end if;

  v_rate := case when coalesce(v_total_meals, 0) > 0 then v_meal_exp * 1000.0 / v_total_meals else 0 end;

  v_see_all := can_see_all_balances(p_mess);
  v_me := my_member_id(p_mess);
  for i in 1..n loop
    if v_see_all or v_ids[i] = v_me then
      v_members := v_members || jsonb_build_object(
        'member_id', v_ids[i], 'display_name', v_names[i],
        'meals_milli', v_meals[i], 'active_days', v_days[i],
        'meal_cost_paisa', v_mc[i], 'shared_cost_paisa', v_sh[i],
        'deposit_paisa', v_dep[i], 'carried_forward_paisa', v_carry[i],
        'balance_paisa', v_dep[i] + v_carry[i] - v_mc[i] - v_sh[i]);
    end if;
  end loop;

  return jsonb_build_object(
    'summary', jsonb_build_object(
      'month', m,
      'is_locked', is_month_locked(p_mess, m),
      'total_meals_milli', coalesce(v_total_meals, 0),
      'meal_expense_paisa', v_meal_exp,
      'shared_expense_paisa', v_shared_total,
      'meal_rate_paisa', v_rate,
      'warnings', v_warn),
    'members', v_members);
end $$;

create function close_month(p_mess uuid, p_month date) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  m date := date_trunc('month', p_month)::date;
  v jsonb; s jsonb;
begin
  if not is_manager(p_mess) then
    raise exception 'only the manager can close a month' using errcode = '42501';
  end if;
  if is_month_locked(p_mess, m) then
    raise exception 'month already closed';
  end if;

  v := calculate_month(p_mess, m);   -- manager সব member দেখে
  s := v->'summary';

  insert into monthly_summary (mess_id, month, member_id, total_meals, meal_rate_paisa,
      meal_cost_paisa, shared_cost_paisa, deposit_paisa, balance_paisa,
      carried_forward_paisa, is_locked, closed_at)
  select p_mess, m, (e->>'member_id')::uuid,
         (e->>'meals_milli')::numeric / 1000, (s->>'meal_rate_paisa')::numeric / 1000,
         (e->>'meal_cost_paisa')::bigint, (e->>'shared_cost_paisa')::bigint,
         (e->>'deposit_paisa')::bigint, (e->>'balance_paisa')::bigint,
         (e->>'carried_forward_paisa')::bigint, true, now()
  from jsonb_array_elements(v->'members') e;

  -- mess total row (এটাই month lock নির্ধারণ করে)
  insert into monthly_summary (mess_id, month, member_id, total_meals, meal_rate_paisa,
      meal_cost_paisa, shared_cost_paisa, deposit_paisa, balance_paisa,
      carried_forward_paisa, is_locked, closed_at)
  select p_mess, m, null,
         (s->>'total_meals_milli')::numeric / 1000, (s->>'meal_rate_paisa')::numeric,
         (s->>'meal_expense_paisa')::bigint, (s->>'shared_expense_paisa')::bigint,
         coalesce(sum((e->>'deposit_paisa')::bigint), 0),
         coalesce(sum((e->>'balance_paisa')::bigint), 0),
         coalesce(sum((e->>'carried_forward_paisa')::bigint), 0), true, now()
  from jsonb_array_elements(v->'members') e;

  return calculate_month(p_mess, m);
end $$;

create function reopen_month(p_mess uuid, p_month date) returns void
language plpgsql security definer set search_path = public as $$
declare m date := date_trunc('month', p_month)::date;
begin
  if not is_manager(p_mess) then
    raise exception 'only the manager can reopen a month' using errcode = '42501';
  end if;
  if not is_month_locked(p_mess, m) then
    raise exception 'month is not closed';
  end if;
  if exists (select 1 from monthly_summary
             where mess_id = p_mess and member_id is null and is_locked
               and month > m) then
    raise exception 'a later month is already closed; reopen it first';
  end if;
  delete from monthly_summary where mess_id = p_mess and month = m;  -- audit_logs-এ delete লেখা থাকে
end $$;

revoke all on function allocate_paisa(bigint, uuid[], bigint[]) from public, anon, authenticated;
revoke all on function calculate_month(uuid, date), close_month(uuid, date), reopen_month(uuid, date)
  from public, anon;
grant execute on function calculate_month(uuid, date), close_month(uuid, date), reopen_month(uuid, date)
  to authenticated;
