// Decides which end-to-end flows a Native build runs, so a feature branch
// waits only for the flows its change can break and the owner branch, which
// ships, always runs every one.
//
//   node scripts/native-ci-plan.mjs --tests <UI test folder> --owner <branch> \
//     --smoke "<classes>" [--full true] [--flows "<classes>"]
//
// Reads the branch from GITHUB_REF_NAME and the changes from Git (HEAD against
// its merge base with the owner branch, which must be fetched). Prints `full=`,
// `scope=` and `flows=` lines for $GITHUB_OUTPUT.

import { execFileSync } from 'node:child_process'
import { existsSync, readdirSync, readFileSync } from 'node:fs'
import { basename, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { parseArgs } from 'node:util'

const TEST_CLASS = /^(?:final )?class (\w+)\s*:\s*(?:XCTestCase|Kore\w*TestCase)\b/gm

/**
 * The flows one run owes. `full` means every flow, with `flows` empty.
 * Throws on an asked flow that does not exist: xcodebuild would run nothing
 * for it and still pass.
 */
export function planFlows({ owner, full, message, changed, asked, classesIn, known, smoke }) {
  const named = [...smoke, ...asked.split(/[\s,]+/).filter(Boolean)]
  const unknown = named.filter((name) => !known.includes(name))
  if (unknown.length > 0) throw new Error(`no such flow: ${unknown.join(', ')}`)
  if (owner || full || message.includes('[full]')) return { full: true, flows: [] }
  const touched = changed.flatMap(classesIn).filter((name) => known.includes(name))
  return { full: false, flows: [...new Set([...named, ...touched])].sort() }
}

function testClasses(source) {
  return [...source.matchAll(TEST_CLASS)].map((match) => match[1]).filter((name) => !name.endsWith('TestCase'))
}

function main() {
  const { values } = parseArgs({
    options: {
      tests: { type: 'string' },
      owner: { type: 'string' },
      smoke: { type: 'string' },
      full: { type: 'string', default: '' },
      flows: { type: 'string', default: '' },
    },
  })
  const git = (...args) => execFileSync('git', args, { encoding: 'utf8' }).trim()
  const classesIn = (path) => (existsSync(path) ? testClasses(readFileSync(path, 'utf8')) : [])
  const base = git('merge-base', `origin/${values.owner}`, 'HEAD')
  const plan = planFlows({
    owner: process.env.GITHUB_REF_NAME === values.owner,
    full: values.full === 'true',
    message: git('log', '-1', '--format=%B'),
    changed: git('diff', '--name-only', base, 'HEAD', '--', values.tests).split('\n').filter(Boolean),
    asked: values.flows,
    classesIn,
    known: readdirSync(values.tests)
      .filter((file) => file.endsWith('.swift'))
      .flatMap((file) => classesIn(join(values.tests, basename(file)))),
    smoke: values.smoke.split(/\s+/).filter(Boolean),
  })
  console.log(`full=${plan.full}`)
  console.log(`scope=${plan.full ? 'full' : 'scoped'}`)
  console.log(`flows=${plan.flows.join(' ')}`)
}

if (process.argv[1] === fileURLToPath(import.meta.url)) main()
