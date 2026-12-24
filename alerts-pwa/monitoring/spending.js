import postgres from 'postgres'

// Fixed, parameterized SELECT. Never return amounts or transaction details.
export const spendingSQL = `
WITH calendar AS (
 SELECT (CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kuala_Lumpur')::date AS today
), plan AS (
 SELECT c.user_id,c.cycle_id,c.opening_balance,c.protected_savings,c.buffer_pct,
 c.next_payday,c.start_date,today
 FROM public.app_user u JOIN public.pay_cycle c ON c.user_id=u.user_id CROSS JOIN calendar
 WHERE u.user_id=$1 AND lower(u.email)=lower($2)
 AND c.is_active='Y' AND c.start_date<=today AND today<c.next_payday
), totals AS (
 SELECT p.today,p.next_payday,p.buffer_pct,
 p.opening_balance-p.protected_savings-COALESCE(x.total,0)-COALESCE((
   SELECT sum(bp.amount) FROM public.bill b JOIN public.bill_payment bp ON b.bill_id=bp.bill_id
   WHERE b.user_id=p.user_id AND b.is_active='Y' AND bp.status='UNPAID'
   AND bp.due_date<p.next_payday
 ),0) AS available, COALESCE(x.spent,0)*100 AS spent_sen
 FROM plan p CROSS JOIN LATERAL (
   SELECT sum(e.amount) AS total,
     sum(e.amount) FILTER (WHERE e.expense_date=p.today AND e.source IS DISTINCT FROM 'BILL') AS spent
   FROM public.expense e WHERE e.user_id=p.user_id AND e.cycle_id=p.cycle_id
   AND e.expense_date BETWEEN p.start_date AND p.today
 ) x
), limits AS (
 SELECT today,available,spent_sen,
 floor(greatest(0,available)*(100-trunc(buffer_pct))/(next_payday-today)) AS safe_sen
 FROM totals
)
SELECT to_char(today,'YYYY-MM-DD') AS day,
 CASE WHEN available<0 THEN 3
      WHEN spent_sen>0 AND spent_sen>=safe_sen THEN 2
      WHEN safe_sen>0 AND spent_sen*5>=safe_sen*4 THEN 1
      ELSE 0 END AS level
FROM limits LIMIT 2`

export function configured(env) {
  return Boolean(
    env.FINANCE_DSN &&
      env.FINANCE_EMAIL &&
      /^[1-9]\d*$/.test(env.FINANCE_UID) &&
      /^[a-f0-9]{32}$/.test(env.FINANCE_LINK || ''),
  )
}

export async function readLevel(sql, uid, email) {
  return sql.begin('read only', async (tx) => {
    const rows = await tx.unsafe(spendingSQL, [uid, email])
    if (rows.length !== 1) return null
    return { day: rows[0].day, level: rows[0].level }
  })
}

export async function poll(env) {
  if (!configured(env)) throw Error('Not configured')
  const uri = new URL(env.FINANCE_DSN)
  if (
    !['postgresql:', 'postgres:'].includes(uri.protocol) ||
    uri.search ||
    uri.hash ||
    !/^aws-\d+-ap-southeast-1\.pooler\.supabase\.com$/.test(uri.hostname) ||
    uri.port !== '6543' ||
    uri.pathname !== '/postgres' ||
    !/^duitsense_alert_reader\.tovjtoigfhjyqjocgrnh$/.test(uri.username)
  )
    throw Error('Restricted project reader required')
  const sql = postgres(env.FINANCE_DSN, {
    max: 1,
    prepare: false,
    fetch_types: false,
    ssl: { rejectUnauthorized: true },
    connect_timeout: 6,
  })
  try {
    return await readLevel(sql, env.FINANCE_UID, env.FINANCE_EMAIL)
  } finally {
    await sql.end({ timeout: 1 })
  }
}

export function evaluate(previous, snapshot) {
  if (!snapshot) return { state: previous, kind: null }
  const { day, level } = snapshot
  if (
    !Number.isInteger(level) ||
    level < 0 ||
    level > 3 ||
    !/^\d{4}-\d{2}-\d{2}$/.test(day)
  )
    throw Error('Bad snapshot')
  const peak = previous?.day === day ? previous.peak : 0
  return {
    state: { day, peak: Math.max(level, peak) },
    kind:
      level > peak
        ? [
            null,
            '80% of daily limit',
            'Daily limit reached',
            'Budget shortfall',
          ][level]
        : null,
  }
}
