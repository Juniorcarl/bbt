-- bbt update 006: cash splits, and deletion that really deletes everything.
-- Run once: Supabase → SQL Editor → New query → paste → Run. Safe to run again.
-- Run it BEFORE releasing the app version that uses it.

-- ---------------------------------------------------------------------------
-- 1. How the user split a cash withdrawal ([{id, cat, sub, amount}, …])
-- ---------------------------------------------------------------------------
alter table public.transactions
  add column if not exists splits jsonb;

alter table public.transactions drop constraint if exists transactions_splits_size;
alter table public.transactions add constraint transactions_splits_size check (
  splits is null or pg_column_size(splits) <= 20000) not valid;

-- ---------------------------------------------------------------------------
-- 2. Profile → Delete all my data. Keeps only the sign-in (email, password).
--    Runs as the database owner because users can't delete their own activity
--    log directly; it only ever touches the signed-in user's rows.
-- ---------------------------------------------------------------------------
create or replace function public.delete_my_data() returns void
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
begin
  if me is null then
    raise exception 'Not signed in';
  end if;
  delete from public.transactions     where user_id = me;
  delete from public.statements       where user_id = me;
  delete from public.category_lessons where user_id = me;
  delete from public.budgets          where user_id = me;
  delete from public.events           where user_id = me;
  update public.profiles
     set full_name = '', phone = '', own_accounts = '{}', not_own_accounts = '{}',
         planned_income = null, planned_savings = null
   where id = me;
  update auth.users
     set raw_user_meta_data = raw_user_meta_data - 'full_name'
   where id = me;
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. Profile → Delete my account. Every bbt table references auth.users with
--    "on delete cascade", so removing the user removes all their rows.
-- ---------------------------------------------------------------------------
create or replace function public.delete_my_account() returns void
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then
    raise exception 'Not signed in';
  end if;
  delete from auth.users where id = auth.uid();
end;
$$;

revoke execute on function public.delete_my_data(), public.delete_my_account() from public, anon;
grant execute on function public.delete_my_data(), public.delete_my_account() to authenticated;
