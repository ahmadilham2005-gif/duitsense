import { randomBytes, randomInt } from 'node:crypto'
import { writeFileSync, existsSync } from 'node:fs'
if (existsSync('.dev.vars') || existsSync('.dev.vars.json'))
  throw Error('Local settings already exist. Keep the existing pair of files.')
const local = {
  PAIR: String(randomInt(10000000, 100000000)),
  HOOK: randomBytes(32).toString('hex'),
}
writeFileSync('.dev.vars.json', JSON.stringify(local), {
  mode: 0o600,
  flag: 'wx',
})
writeFileSync(
  '.dev.vars',
  Object.entries(local)
    .map(([k, v]) => k + '=' + v)
    .join('\n'),
  { mode: 0o600, flag: 'wx' },
)
console.log(
  'Local credentials created. Read PAIR from .dev.vars for manual testing.',
)
