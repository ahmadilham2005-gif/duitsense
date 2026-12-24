import assert from 'node:assert/strict'
import postgres from 'postgres'
import { evaluate, readLevel, configured } from './spending.js'

const dir = process.env.DISPOSABLE_PG
if (!/^\/tmp\/duit-fin-test\.[a-zA-Z0-9]+$/.test(dir || ''))
  throw Error('Use test.command')
const db = postgres({
  host: dir,
  user: 'postgres',
  database: 'postgres',
  max: 1,
  prepare: false,
})
try {
  await db.unsafe(`
 create table app_user(user_id bigint primary key, email text);
 create table pay_cycle(user_id bigint,cycle_id bigint,start_date date,next_payday date,is_active text,opening_balance numeric,protected_savings numeric,buffer_pct numeric);
 create table bill(user_id bigint,bill_id bigint,is_active text);
 create table bill_payment(bill_id bigint,due_date date,amount numeric,status text);
 create table expense(user_id bigint,cycle_id bigint,expense_date date,amount numeric,source text);
 insert into app_user values (1,'qa@example.com'),(2,'other@example.com');
 insert into pay_cycle select 1,5,d-2,d+1,'Y',150,10,0 from (select (now() at time zone 'Asia/Kuala_Lumpur')::date d) t;
 insert into bill values (1,3,'Y'),(2,4,'Y');
 insert into bill_payment select 3,start_date,20,'UNPAID' from pay_cycle;
 insert into bill_payment select 3,next_payday,500,'UNPAID' from pay_cycle;
 insert into bill_payment select 4,start_date,900,'UNPAID' from pay_cycle;
 insert into expense select 1,5,next_payday-1,30,'BILL' from pay_cycle;
 insert into expense select 2,5,next_payday-1,999,'MANUAL' from pay_cycle;
 insert into expense select 1,5,next_payday,999,'MANUAL' from pay_cycle;
 insert into expense select 1,5,next_payday-1,40,'MANUAL' from pay_cycle;
 create role alert_reader;
 grant select on all tables in schema public to alert_reader;
 set role alert_reader;
 `)
  const read = () => readLevel(db, '1', 'QA@example.com')
  assert.equal(await readLevel(db, '2', 'qa@example.com'), null)
  assert.equal(await readLevel(db, '1', 'unknown@example.com'), null)
  let snap = await read()
  assert.equal(snap.level, 1)
  let first = evaluate(null, snap)
  assert.equal(first.kind, '80% of daily limit')
  assert.equal(evaluate(first.state, snap).kind, null)
  assert.equal(
    evaluate(first.state, { ...snap, day: '2027-06-10' }).kind,
    first.kind,
  )
  async function spend(n) {
    await db.unsafe('reset role')
    await db`update expense set amount=${n} where amount<999 and source='MANUAL'`
    await db.unsafe('set role alert_reader')
    return read()
  }
  assert.equal((await spend(39.99)).level, 0)
  assert.equal(
    evaluate(first.state, await spend(45)).kind,
    'Daily limit reached',
  )
  assert.equal((await spend(90)).level, 2)
  assert.equal((await spend(90.01)).level, 3)
  assert.equal(configured({}), false)
  console.log(
    'PASS: PostgreSQL read-only role, user isolation, missing account, protected savings, bill exclusions, payday, 80%, 100%, shortfall, deduplication and date rollover',
  )
} finally {
  await db.end()
}
