-- bbt update 008: never keep the name of an uploaded file.
-- Banks often put the account number or the customer's name in it.
-- Run once: Supabase → SQL Editor → New query → paste → Run. Safe to run again.

-- 1. Clean the names already saved (this can't be undone).
update public.statements set file_name = 'Statement' where file_name <> 'Statement';

-- 2. Do the same for every new statement, so older versions of the app that
--    still send the real name are covered too.
create or replace function public.drop_file_name() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.file_name := 'Statement';
  return new;
end;
$$;

drop trigger if exists statements_drop_file_name on public.statements;
create trigger statements_drop_file_name
  before insert or update on public.statements
  for each row execute function public.drop_file_name();
