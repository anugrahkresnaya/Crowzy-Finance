-- Balance corrections: the entry the app writes when an account's real balance
-- differs from the one it worked out. It is an ordinary transaction in one of
-- two global categories, an income when the real balance is higher and an
-- expense when it is lower.
--
-- Additive and idempotent. Run this once, before releasing the app version
-- that can correct a balance, in the SQL editor (the migration history here
-- does not match the live project, so `supabase db push` refuses; never run
-- `migration repair`).
--
-- Fixed UUIDs must match lib/core/constants/default_categories.dart.

insert into public.categories (id, name, icon, type) values
  ('00000000-0000-4000-8000-000000000015', 'Balance correction', 'check', 'income'),
  ('00000000-0000-4000-8000-000000000016', 'Balance correction', 'check', 'expense')
on conflict (id) do nothing;

-- Second step, by hand: evaluate_alerts() must not count these as spending.
-- The live function already skips the two transfer categories (…0013 and
-- …0014), and the copy in this repo is older than the live one. So read the
-- live definition first:
--
--   select pg_get_functiondef('public.evaluate_alerts'::regproc);
--
-- then add …0015 and …0016 to the list of categories it leaves out, wherever
-- it leaves out …0013 and …0014, and run the edited `create or replace`.
