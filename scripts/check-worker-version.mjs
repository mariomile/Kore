// One Kore Cloud version names one Worker. The apps install a published Worker
// only when its number is newer, so a change shipped under the old number
// never reaches anyone.
//
//   node scripts/check-worker-version.mjs [branch]
//
// Compares the Worker just built (`pnpm --filter @kore/cloud build`) with the
// one on `branch`, by default the published one (origin/kore-cloud-worker).
import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'

const VERSION_FILE = 'packages/core/src/cloud/worker-version.ts'
const BUILT = 'apps/cloud/dist/worker/worker.js'

/** Whether version `one` comes after `other`, number by number. */
function isNewer(one, other) {
  return one.localeCompare(other, 'en', { numeric: true }) > 0
}

/** What is wrong with shipping `built` over `published`, or null. */
export function versionFault(built, published) {
  if (built.worker === published.worker || isNewer(built.version, published.version)) return null
  return `The Worker changed but is ${built.version}, not newer than ${published.version}, so no app would install it: raise WORKER_VERSION in ${VERSION_FILE}.`
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const branch = process.argv[2] ?? 'origin/kore-cloud-worker'
  const show = (file) =>
    execFileSync('git', ['show', `${branch}:${file}`], { encoding: 'utf8', maxBuffer: 2 ** 28 })
  const version = /WORKER_VERSION = '([^']+)'/.exec(readFileSync(VERSION_FILE, 'utf8'))[1]
  const fault = versionFault(
    { version, worker: readFileSync(BUILT, 'utf8') },
    { version: show('version').trim(), worker: show('worker.js') },
  )
  if (fault) {
    console.error(fault)
    process.exit(1)
  }
  console.log(`check-worker-version: ${version} can ship.`)
}
