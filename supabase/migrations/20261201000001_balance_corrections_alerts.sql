-- Makes evaluate_alerts() leave balance corrections out, as it already leaves
-- out the two transfer categories.
--
-- This is the LIVE definition of the function (read from the project with
-- pg_get_functiondef) with three changes, all marked "-- changed":
--   1. the list of excluded categories now also holds Balance correction
--      (income and expense, …0015 and …0016), and is renamed accordingly;
--   2. rule B (overspend) now uses that list too. It used none before: a
--      transfer's two legs cancel there, but a correction does not, so one would
--      count as spending or earning and could raise a false alert.
-- Rules A and D keep their behaviour; they now also skip corrections.
--
-- Run once in the SQL editor, after 20261201000000_balance_corrections.sql.
-- `create or replace` keeps the function's grants and its cron schedule.

CREATE OR REPLACE FUNCTION public.evaluate_alerts()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_period text := to_char(date_trunc('month', now()), 'YYYY-MM');
  v_month_start timestamptz := date_trunc('month', now());
  v_prev_month_start timestamptz := date_trunc('month', now()) - interval '1 month';
  v_threshold numeric := 1.25;   -- category spend > 125% of previous period
  v_pace_ratio numeric := 0.75;  -- wishlist behind 75% of linear-pace expectation
  v_inserted integer := 0;
  v_count integer;
  -- changed: was v_transfer_category_ids, with only the two transfer ids
  v_excluded_category_ids uuid[] := array[
    '00000000-0000-4000-8000-000000000013'::uuid, -- Transfer In
    '00000000-0000-4000-8000-000000000014'::uuid, -- Transfer Out
    '00000000-0000-4000-8000-000000000015'::uuid, -- Balance correction (income)
    '00000000-0000-4000-8000-000000000016'::uuid  -- Balance correction (expense)
  ];
begin

  -- Rule A: category_spike — this month's category expense > 1.25x last month's
  with cur_month as (
    select user_id, category_id, sum(amount) as total
    from transactions
    where type = 'expense' and is_deleted = false and date >= v_month_start
      and category_id != all(v_excluded_category_ids) -- changed
    group by user_id, category_id
  ),
  prev_month as (
    select user_id, category_id, sum(amount) as total
    from transactions
    where type = 'expense' and is_deleted = false
      and date >= v_prev_month_start and date < v_month_start
      and category_id != all(v_excluded_category_ids) -- changed
    group by user_id, category_id
  )
  insert into alerts (user_id, type, category_id, period, message, metadata)
  select
    cur.user_id,
    'category_spike',
    cur.category_id,
    v_period,
    format(
      '%s spending is up %s%% this month — %s vs %s last month.',
      c.name,
      round(((cur.total - prev.total) / prev.total) * 100),
      format_rp(cur.total),
      format_rp(prev.total)
    ),
    jsonb_build_object(
      'current_amount', cur.total,
      'previous_amount', prev.total,
      'percent_change', round(((cur.total - prev.total) / prev.total) * 100, 1)
    )
  from cur_month cur
  join prev_month prev on prev.user_id = cur.user_id and prev.category_id = cur.category_id
  join categories c on c.id = cur.category_id
  where prev.total > 0
    and cur.total > prev.total * v_threshold
    and not exists (
      select 1 from alerts a
      where a.user_id = cur.user_id and a.type = 'category_spike'
        and a.category_id = cur.category_id and a.period = v_period
    )
  on conflict (user_id, type, category_id, period) do nothing;
  get diagnostics v_count = row_count;
  v_inserted := v_inserted + v_count;

  -- Rule B: overspend — this month's total expense > total income
  with monthly_totals as (
    select
      user_id,
      coalesce(sum(amount) filter (where type = 'income'), 0) as income,
      coalesce(sum(amount) filter (where type = 'expense'), 0) as expense
    from transactions
    where is_deleted = false and date >= v_month_start
      and category_id != all(v_excluded_category_ids) -- changed
    group by user_id
  )
  insert into alerts (user_id, type, category_id, period, message, metadata)
  select
    t.user_id,
    'overspend',
    null,
    v_period,
    format(
      'You''ve spent %s more than you''ve earned this month (%s income vs %s expenses).',
      format_rp(t.expense - t.income), format_rp(t.income), format_rp(t.expense)
    ),
    jsonb_build_object(
      'current_amount', t.expense,
      'previous_amount', t.income,
      'percent_change', case when t.income > 0
        then round(((t.expense - t.income) / t.income) * 100, 1) else null end
    )
  from monthly_totals t
  where t.expense > t.income
    and not exists (
      select 1 from alerts a
      where a.user_id = t.user_id and a.type = 'overspend'
        and a.category_id is null and a.period = v_period
    )
  on conflict (user_id, type, category_id, period) do nothing;
  get diagnostics v_count = row_count;
  v_inserted := v_inserted + v_count;

  -- Rule C: wishlist_off_pace — actual savings behind linear-pace expectation
  -- for the goal's deadline. Only evaluated for active, non-expired goals
  -- that have a deadline (pacing is undefined without one). Message is
  -- percent-only, no amount to format.
  with paced as (
    select
      w.*,
      least(
        greatest(
          extract(epoch from (now() - w.created_at))
            / nullif(extract(epoch from (w.deadline - w.created_at)), 0),
          0
        ),
        1
      ) as expected_fraction
    from wishlist w
    where w.is_deleted = false
      and w.deadline is not null
      and w.deadline > now()
      and w.current_amount < w.target_amount
  )
  insert into alerts (user_id, type, category_id, period, message, metadata)
  select
    p.user_id,
    'wishlist_off_pace',
    null,
    v_period,
    format(
      '"%s" is behind pace — you''re at %s%% but should be around %s%% by now.',
      p.name,
      round((p.current_amount / p.target_amount) * 100),
      round(p.expected_fraction * 100)
    ),
    jsonb_build_object(
      'goal_id', p.id,
      'current_amount', p.current_amount,
      'previous_amount', round(p.target_amount * p.expected_fraction, 2),
      'percent_change', round(
        ((p.current_amount - (p.target_amount * p.expected_fraction))
          / nullif(p.target_amount * p.expected_fraction, 0)) * 100, 1)
    )
  from paced p
  where p.expected_fraction > 0
    and p.current_amount < (p.target_amount * p.expected_fraction * v_pace_ratio)
    and not exists (
      select 1 from alerts a
      where a.user_id = p.user_id and a.type = 'wishlist_off_pace'
        and a.period = v_period and a.metadata->>'goal_id' = p.id::text
    );
  get diagnostics v_count = row_count;
  v_inserted := v_inserted + v_count;

  -- Rule D: budget_exceeded — this month's category expense > the user's
  -- configured monthly_limit for that category.
  with cur_month as (
    select user_id, category_id, sum(amount) as total
    from transactions
    where type = 'expense' and is_deleted = false and date >= v_month_start
      and category_id != all(v_excluded_category_ids) -- changed
    group by user_id, category_id
  )
  insert into alerts (user_id, type, category_id, period, message, metadata)
  select
    b.user_id,
    'budget_exceeded',
    b.category_id,
    v_period,
    format(
      '%s is over budget this month — %s spent vs a %s limit.',
      c.name, format_rp(cur.total), format_rp(b.monthly_limit)
    ),
    jsonb_build_object(
      'current_amount', cur.total,
      'previous_amount', b.monthly_limit,
      'percent_change', round(((cur.total - b.monthly_limit) / b.monthly_limit) * 100, 1)
    )
  from budgets b
  join cur_month cur on cur.user_id = b.user_id and cur.category_id = b.category_id
  join categories c on c.id = b.category_id
  where b.is_deleted = false
    and cur.total > b.monthly_limit
    and not exists (
      select 1 from alerts a
      where a.user_id = b.user_id and a.type = 'budget_exceeded'
        and a.category_id = b.category_id and a.period = v_period
    )
  on conflict (user_id, type, category_id, period) do nothing;
  get diagnostics v_count = row_count;
  v_inserted := v_inserted + v_count;

  return v_inserted;
end;
$function$;
