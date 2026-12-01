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

-- Second step: 20261201000001_balance_corrections_alerts.sql makes evaluate_alerts()
-- leave these two categories out. Run it after this file.
