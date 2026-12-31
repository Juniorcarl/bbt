// Checks that one signed-in user can never read or change another's data.
// Runs the real SQL files in a throwaway in-memory Postgres; it never touches
// the live project.
//
//   cd supabase/tests
//   npm install --no-save @electric-sql/pglite
//   node two_users.mjs
import { readFileSync } from 'node:fs';
import { PGlite } from '@electric-sql/pglite';
import { pg_trgm } from '@electric-sql/pglite/contrib/pg_trgm';

const db = await PGlite.create({ extensions: { pg_trgm } });
const A = 'aaaaaaaa-0000-4000-8000-000000000001', B = 'bbbbbbbb-0000-4000-8000-000000000002';
let failed = 0;
const check = (name, ok, got = '') => {
  if (!ok) failed++;
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${name}${ok ? '' : ` -> ${JSON.stringify(got)}`}`);
};

// The parts of Supabase the SQL files rely on, with its default grants.
await db.exec(`
  create role anon; create role authenticated; create role service_role bypassrls;
  create schema auth;
  create table auth.users (id uuid primary key, email text, raw_user_meta_data jsonb default '{}',
    created_at timestamptz default now(), last_sign_in_at timestamptz);
  create function auth.uid() returns uuid language sql stable as
    $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
  grant usage on schema public, auth to anon, authenticated, service_role;
  grant execute on function auth.uid() to anon, authenticated;
  alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
  alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
  alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;`);
const sql = (f) => readFileSync(new URL(`../${f}`, import.meta.url), 'utf8');
for (const f of ['schema.sql', '005_security.sql', '006_splits_and_deletion.sql', '007_merchants.sql']) await db.exec(sql(f));

// Runs one statement as a role, the way the Supabase API does.
async function as(role, uid, q, params = []) {
  try {
    return await db.transaction(async (tx) => {
      await tx.query(`select set_config('request.jwt.claim.sub', $1, true)`, [uid ?? '']);
      await tx.exec(`set local role ${role}`);
      const r = await tx.query(q, params);
      return { rows: r.rows, n: r.affectedRows ?? 0 };
    });
  } catch (e) {
    return { error: e.message, code: e.code };
  }
}
const admin = async (q, p) => (await db.query(q, p)).rows;
const denied = (r) => r.code === '42501';

await db.query(`insert into auth.users (id, email, raw_user_meta_data) values
  ($1, 'a@example.com', '{"full_name":"User A"}'), ($2, 'b@example.com', '{"full_name":"User B"}')`, [A, B]);

// Each user saves their own data, as the app does.
const st = {};
for (const u of [A, B]) {
  const s = await as('authenticated', u, `insert into statements (user_id, file_name) values ($1, '62012345678 Nov.pdf') returning id`, [u]);
  st[u] = s.rows?.[0]?.id;
  check(`${u === A ? 'A' : 'B'} can save a statement`, !!st[u], s);
}
check('before 008 the file name is kept as sent', (await admin(`select file_name from statements limit 1`))[0].file_name.startsWith('62012345678'));
await db.exec(sql('008_file_names.sql'));
await db.exec(sql('008_file_names.sql')); // safe to run twice
check('008 cleans names already saved', (await admin(`select 1 from statements where file_name <> 'Statement'`)).length === 0);

for (const u of [A, B]) {
  const own = [
    [`insert into transactions (user_id, statement_id, date, name, amount, category, fingerprint) values ($1, $2, '2026-11-01', 'Shop', -50, 'food', 'f1')`, [u, st[u]]],
    [`insert into category_lessons (user_id, text, merchant_key, category) values ($1, 'shop', 'shop', 'food')`, [u]],
    [`insert into budgets (user_id, category, monthly_limit) values ($1, 'food', 100)`, [u]],
    [`insert into events (user_id, type) values ($1, 'signed_in')`, [u]],
  ];
  for (const [q, p] of own) { const r = await as('authenticated', u, q, p); check(`own ${q.split(' ')[2]} saved`, r.n === 1, r); }
}

const tables = { profiles: 'id', statements: 'user_id', transactions: 'user_id', category_lessons: 'user_id', budgets: 'user_id', events: 'user_id' };
const change = { profiles: `full_name = 'x'`, statements: `bank = 'x'`, transactions: `amount = 1`, category_lessons: `category = 'x'`, budgets: `monthly_limit = 1`, events: `type = 'x'` };
const snapshot = async () => JSON.stringify(await Promise.all(Object.entries(tables).map(([t, c]) => admin(`select * from ${t} where ${c} = $1 order by 1`, [A]))));
const before = await snapshot();

for (const [t, c] of Object.entries(tables)) {
  const mine = await as('authenticated', B, `select ${c} as owner from ${t}`);
  check(`B sees only B's ${t}`, mine.rows?.length > 0 && mine.rows.every((r) => r.owner === B), mine);
  const theirs = await as('authenticated', B, `select * from ${t} where ${c} = $1`, [A]);
  check(`B cannot read A's ${t}`, theirs.rows?.length === 0, theirs);
  const up = await as('authenticated', B, `update ${t} set ${change[t]} where ${c} = $1`, [A]);
  check(`B cannot change A's ${t}`, up.n === 0 || denied(up), up);
  const del = await as('authenticated', B, `delete from ${t} where ${c} = $1`, [A]);
  check(`B cannot delete A's ${t}`, del.n === 0 || denied(del), del);
  const give = await as('authenticated', B, `update ${t} set ${c} = $1 where ${c} = $2`, [A, B]);
  check(`B cannot hand B's ${t} to A`, give.n === 0 || denied(give), give);
  for (const q of [`select * from ${t}`, `delete from ${t}`]) {
    const out = await as('anon', null, q);
    check(`signed out: no ${q.split(' ')[0]} on ${t}`, denied(out), out);
  }
}
const forged = [
  [`insert into statements (user_id, file_name) values ($1, 'x')`],
  [`insert into transactions (user_id, date, name, amount, category, fingerprint) values ($1, '2026-11-01', 'x', 1, 'food', 'zz')`],
  [`insert into transactions (user_id, date, name, amount, category, fingerprint) values ($1, '2026-11-01', 'x', 1, 'food', 'f1') on conflict (user_id, fingerprint) do update set amount = 999`],
  [`insert into category_lessons (user_id, text, merchant_key, category) values ($1, 'x', 'x', 'food')`],
  [`insert into budgets (user_id, category, monthly_limit) values ($1, 'x', 1)`],
  [`insert into events (user_id, type) values ($1, 'x')`],
];
for (const [q] of forged) { const r = await as('authenticated', B, q, [A]); check(`B cannot add to A's ${q.split(' ')[2]}${q.includes('conflict') ? ' (upsert)' : ''}`, denied(r), r); }

check('users cannot read the admin overview', denied(await as('authenticated', B, 'select * from admin_overview')));
check('users cannot edit the merchant list', denied(await as('authenticated', B, `insert into categories (id, label) values ('x', 'x')`)));
check('users cannot read the sign-in table', denied(await as('authenticated', B, 'select * from auth.users')));
check('signed out: cannot call delete_my_data', denied(await as('anon', null, 'select delete_my_data()')));
check('signed out: cannot call delete_my_account', denied(await as('anon', null, 'select delete_my_account()')));
check(`A's data is unchanged after everything B tried`, (await snapshot()) === before);

// An older app version still sends the real file name.
await as('authenticated', B, `insert into statements (user_id, file_name) values ($1, '62098765432.pdf')`, [B]);
await as('authenticated', B, `update statements set file_name = '62098765432.pdf' where user_id = $1`, [B]);
check('a real file name can no longer be saved', (await admin(`select 1 from statements where file_name <> 'Statement'`)).length === 0);

// Deleting really deletes, and only your own.
await as('authenticated', B, 'select delete_my_data()');
const left = await Promise.all(['statements', 'transactions', 'category_lessons', 'budgets', 'events'].map((t) => admin(`select 1 from ${t} where user_id = $1`, [B])));
check(`delete my data removes all of B's rows`, left.every((r) => r.length === 0), left);
await as('authenticated', B, 'select delete_my_account()');
check(`delete my account removes B's sign-in`, (await admin('select id from auth.users')).map((r) => r.id).join() === A);
check(`A's data survives B leaving`, (await snapshot()) === before);

console.log(failed ? `\n${failed} FAILED` : '\nAll checks passed');
process.exit(failed ? 1 : 0);
