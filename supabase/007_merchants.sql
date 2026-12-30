-- bbt 007: the merchant list the app downloads (lib/data/merchant_store.dart).
-- A copy of what the live project already has, so a new project can be built
-- from this folder. Safe to run again: existing rows are kept as they are, and
-- merchants are only added when the table is empty.

create extension if not exists pg_trgm with schema public;

create table if not exists public.categories (
  id          text primary key,
  parent_id   text references public.categories (id),
  label       text not null,
  sort        int default 0,
  updated_at  timestamptz default now()
);

create table if not exists public.merchants (
  id           uuid primary key default gen_random_uuid(),
  name         text not null,
  category_id  text not null references public.categories (id),
  is_chain     boolean default false,
  town         text,
  status       text default 'verified',   -- only 'verified' reaches the app
  updated_at   timestamptz default now()
);

-- Spellings a bank might print, lower-case letters and single spaces only.
create table if not exists public.merchant_aliases (
  alias        text not null,
  merchant_id  uuid not null references public.merchants (id) on delete cascade,
  updated_at   timestamptz default now(),
  primary key (alias, merchant_id)
);
create index if not exists merchant_aliases_trgm on public.merchant_aliases using gin (alias public.gin_trgm_ops);

-- Words that hint at a category ("salon" → hair & beauty).
create table if not exists public.cue_words (
  word         text primary key,
  category_id  text not null references public.categories (id),
  strength     real not null check (strength >= 0 and strength <= 1),
  updated_at   timestamptz default now()
);

create or replace function public.touch_updated_at() returns trigger
language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists t1 on public.categories;
create trigger t1 before update on public.categories for each row execute function public.touch_updated_at();
drop trigger if exists t2 on public.merchants;
create trigger t2 before update on public.merchants for each row execute function public.touch_updated_at();
drop trigger if exists t3 on public.merchant_aliases;
create trigger t3 before update on public.merchant_aliases for each row execute function public.touch_updated_at();
drop trigger if exists t4 on public.cue_words;
create trigger t4 before update on public.cue_words for each row execute function public.touch_updated_at();

-- Anyone may read (the app syncs before sign-in). Nobody can write from the
-- app: there is no insert, update or delete policy.
alter table public.categories       enable row level security;
alter table public.merchants        enable row level security;
alter table public.merchant_aliases enable row level security;
alter table public.cue_words        enable row level security;
grant select on public.categories, public.merchants, public.merchant_aliases, public.cue_words to anon, authenticated;

drop policy if exists "read categories" on public.categories;
create policy "read categories" on public.categories for select using (true);
drop policy if exists "read verified merchants" on public.merchants;
create policy "read verified merchants" on public.merchants for select using (status = 'verified');
drop policy if exists "read aliases" on public.merchant_aliases;
create policy "read aliases" on public.merchant_aliases for select using (true);
drop policy if exists "read cues" on public.cue_words;
create policy "read cues" on public.cue_words for select using (true);

-- To add a merchant from the SQL editor:
--   select add_merchant('Choppies', 'groceries', true, array['choppies hyper']);
create or replace function public.add_merchant(p_name text, p_cat text, p_chain boolean, p_aliases text[]) returns void
language plpgsql as $$
declare
  mid uuid;
  a text;
begin
  insert into merchants (name, category_id, is_chain) values (p_name, p_cat, p_chain) returning id into mid;
  foreach a in array p_aliases || array[p_name] loop
    insert into merchant_aliases (alias, merchant_id)
    values (trim(regexp_replace(lower(a), '[^a-z]+', ' ', 'g')), mid)
    on conflict do nothing;
  end loop;
end;
$$;

-- ---------------------------------------------------------------------------
-- Data
-- ---------------------------------------------------------------------------
insert into public.categories (id, parent_id, label, sort) values
  ('food', null, 'Food & Groceries', 1), ('transport', null, 'Transport', 2), ('housing', null, 'Housing', 3),
  ('bills', null, 'Bills & Airtime', 4), ('insurance', null, 'Insurance', 5),
  ('entertainment', null, 'Entertainment', 6), ('personal', null, 'Personal', 7), ('health', null, 'Health', 8),
  ('education', null, 'Education', 9), ('shopping', null, 'Shopping', 10),
  ('savings', null, 'Savings & Investments', 11), ('family', null, 'Family & Obligations', 12),
  ('debt', null, 'Debt & Loans', 13)
on conflict do nothing;
insert into public.categories (id, parent_id, label, sort) values
  ('airtime', 'bills', 'Airtime & data', 1), ('tv_internet', 'bills', 'TV & internet', 2),
  ('eating_out', 'entertainment', 'Eating out', 1), ('alcohol', 'entertainment', 'Alcohol', 2),
  ('going_out', 'entertainment', 'Going out', 3), ('subscriptions', 'entertainment', 'Subscriptions', 4),
  ('betting', 'entertainment', 'Betting', 5), ('groceries', 'food', 'Groceries', 1),
  ('rent', 'housing', 'Rent', 1), ('electricity', 'housing', 'Electricity', 2), ('water', 'housing', 'Water', 3),
  ('funeral', 'insurance', 'Funeral policy', 1), ('medical_aid', 'insurance', 'Medical aid', 2),
  ('toiletries', 'personal', 'Toiletries', 1), ('hair_beauty', 'personal', 'Hair & beauty', 2),
  ('clothing', 'personal', 'Clothing', 3), ('hardware', 'shopping', 'Hardware & home', 1),
  ('electronics', 'shopping', 'Electronics & online', 2), ('fuel', 'transport', 'Fuel', 1),
  ('rides', 'transport', 'Rides & combis', 2), ('travel', 'transport', 'Travel', 3)
on conflict do nothing;

do $$
begin
  if exists (select 1 from public.merchants) then
    return;
  end if;
  -- The name itself is always added as a spelling; the array holds the others.
  perform public.add_merchant(m.name, m.cat, m.chain, m.aliases) from (values
    ('Ackermans', 'clothing', true, '{}'::text[]),
    ('Bayport', 'debt', true, '{}'),
    ('BeMobile', 'airtime', true, '{be mobile}'),
    ('Betway', 'betting', true, '{}'),
    ('Bomaid', 'medical_aid', false, '{}'),
    ('Botswana Power Corporation', 'electricity', false, '{bpc,bpc prepaid}'),
    ('BPOMAS', 'medical_aid', false, '{}'),
    ('BTC', 'airtime', true, '{btc botswana,botswana telecommunications}'),
    ('Builders Warehouse', 'hardware', true, '{builders}'),
    ('Caltex', 'fuel', true, '{}'),
    ('Cashbuild', 'hardware', true, '{}'),
    ('Chicken Licken', 'eating_out', true, '{}'),
    ('Choppies', 'groceries', true, '{choppies hyper,choppies supermarket}'),
    ('Clicks', 'toiletries', true, '{}'),
    ('Debonairs', 'eating_out', true, '{debonairs pizza}'),
    ('Dis-Chem', 'toiletries', true, '{dischem}'),
    ('DStv', 'tv_internet', true, '{gotv,multichoice}'),
    ('Edgars', 'clothing', true, '{}'),
    ('Engen', 'fuel', true, '{engen service station}'),
    ('Food Lover''s Market', 'groceries', true, '{food lovers}'),
    ('Foschini', 'clothing', true, '{}'),
    ('Game', 'electronics', true, '{}'),
    ('Hungry Lion', 'eating_out', true, '{}'),
    ('Jet', 'clothing', true, '{}'),
    ('KFC', 'eating_out', true, '{kentucky}'),
    ('Letshego', 'debt', true, '{}'),
    ('Liquorama', 'alcohol', true, '{}'),
    ('Mascom', 'airtime', true, '{mascom airtime,mascom wireless}'),
    ('Mr Price', 'clothing', true, '{mrp}'),
    ('Mugg & Bean', 'eating_out', true, '{mugg and bean}'),
    ('Nando''s', 'eating_out', true, '{nandos}'),
    ('Ocean Basket', 'eating_out', true, '{}'),
    ('Orange', 'airtime', true, '{orange airtime,orange botswana}'),
    ('Pep', 'clothing', true, '{pep stores}'),
    ('Pick n Pay', 'groceries', true, '{picknpay,pnp}'),
    ('Puma Energy', 'fuel', true, '{puma}'),
    ('Sefalana', 'groceries', true, '{sefalana cash and carry,sefalana hyper}'),
    ('Shell', 'fuel', true, '{shell service station}'),
    ('Shoprite', 'groceries', true, '{shoprite checkers}'),
    ('Spar', 'groceries', true, '{super spar,superspar}'),
    ('Spur', 'eating_out', true, '{spur steak ranches}'),
    ('Steers', 'eating_out', true, '{}'),
    ('Takealot', 'electronics', false, '{}'),
    ('TotalEnergies', 'fuel', true, '{total,total energies}'),
    ('Truworths', 'clothing', true, '{}'),
    ('Water Utilities Corporation', 'water', false, '{wuc}'),
    ('Wimpy', 'eating_out', true, '{}'),
    ('Woolworths', 'groceries', true, '{woolies}')
  ) as m (name, cat, chain, aliases);
end;
$$;

insert into public.cue_words (word, category_id, strength) values
  ('liquor', 'alcohol', 0.95), ('pub', 'alcohol', 0.85), ('shebeen', 'alcohol', 0.9), ('tavern', 'alcohol', 0.85),
  ('wine', 'alcohol', 0.7), ('bakery', 'eating_out', 0.7), ('bistro', 'eating_out', 0.9),
  ('braai', 'eating_out', 0.8), ('burger', 'eating_out', 0.9), ('cafe', 'eating_out', 0.85),
  ('chicken', 'eating_out', 0.6), ('coffee', 'eating_out', 0.8), ('eats', 'eating_out', 0.9),
  ('grill', 'eating_out', 0.8), ('kitchen', 'eating_out', 0.8), ('nyama', 'eating_out', 0.85),
  ('pizza', 'eating_out', 0.95), ('restaurant', 'eating_out', 0.95), ('shisanyama', 'eating_out', 0.95),
  ('steakhouse', 'eating_out', 0.95), ('takeaway', 'eating_out', 0.9), ('college', 'education', 0.9),
  ('creche', 'education', 0.9), ('school', 'education', 0.85), ('tuition', 'education', 0.95),
  ('university', 'education', 0.95), ('diesel', 'fuel', 0.95), ('filling', 'fuel', 0.6), ('fuel', 'fuel', 0.95),
  ('petrol', 'fuel', 0.95), ('funeral', 'funeral', 0.9), ('bar', 'going_out', 0.4), ('cinema', 'going_out', 0.95),
  ('club', 'going_out', 0.4), ('lounge', 'going_out', 0.7), ('butchery', 'groceries', 0.9),
  ('grocer', 'groceries', 0.9), ('hyper', 'groceries', 0.6), ('supermarket', 'groceries', 0.95),
  ('tuckshop', 'groceries', 0.9), ('wholesale', 'groceries', 0.7), ('barber', 'hair_beauty', 0.95),
  ('beauty', 'hair_beauty', 0.8), ('braids', 'hair_beauty', 0.9), ('hair', 'hair_beauty', 0.8),
  ('nails', 'hair_beauty', 0.9), ('salon', 'hair_beauty', 0.95), ('hardware', 'hardware', 0.9),
  ('chemist', 'health', 0.9), ('clinic', 'health', 0.95), ('dental', 'health', 0.95), ('dentist', 'health', 0.95),
  ('hospital', 'health', 0.95), ('pharmacy', 'health', 0.95), ('insurance', 'insurance', 0.9),
  ('rent', 'rent', 0.7), ('cab', 'rides', 0.5), ('combi', 'rides', 0.9), ('taxi', 'rides', 0.9),
  ('furniture', 'shopping', 0.8)
on conflict do nothing;
