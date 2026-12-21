// Decides which tests a Native build runs, so a feature branch waits only for
// the ones its change can break.
//
//   node scripts/native-ci-plan.mjs --name flows --app "<folders>" \
//     --tests <test folder> --owner <branch> --smoke "<classes>" \
//     [--full true] [--ask "<classes or Class/testName>"] [--since <sha>]
//
// Prints `full=`, `scope=` and `<name>=` lines for $GITHUB_OUTPUT. The change
// is HEAD against --since; without it, or when a force push dropped it, HEAD against its merge base with the owner branch, which
// must be fetched.

import { execFileSync } from 'node:child_process'
import { readdirSync, readFileSync } from 'node:fs'
import { basename, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { parseArgs } from 'node:util'

const TEST_CLASS = /^(?:@MainActor )?(?:final )?class (\w+)\s*:\s*\w*TestCase\b/gm
const TEST_NAME = /^\w+(?:\/\w+)?$/

/**
 * The tests one run owes: the smoke classes, the ones asked for, every class
 * of a test file that changed, and `FooTests`/`FooFlowUITests` for a changed
 * `Foo.swift`. A full run owes everything, with `tests` empty.
 *
 * `classes` maps each test file's name to the classes in it. Throws on a class
 * that does not exist: xcodebuild would run nothing for it and still pass.
 */
export function planTests({ full, message, changed, asked, smoke, classes }) {
  const known = new Set(Object.values(classes).flat())
  const named = [...smoke, ...asked]
  const unknown = named.filter((name) => !TEST_NAME.test(name) || !known.has(name.split('/')[0]))
  if (unknown.length > 0) throw new Error(`no such test: ${unknown.join(', ')}`)
  if (full || message.includes('[full]')) return { full: true, tests: [] }
  const touched = changed
    .filter((path) => path.endsWith('.swift'))
    .map((path) => basename(path))
    .flatMap((file) => {
      const stem = basename(file, '.swift')
      return [...(classes[file] ?? []), `${stem}Tests`, `${stem}FlowUITests`]
    })
    .filter((name) => known.has(name))
  return { full: false, tests: [...new Set([...named, ...touched])].sort() }
}

function words(text) {
  return text.split(/[\s,]+/).filter(Boolean)
}

function testClasses(folder) {
  const files = readdirSync(folder).filter((file) => file.endsWith('.swift'))
  return Object.fromEntries(
    files.map((file) => {
      const source = readFileSync(join(folder, file), 'utf8')
      const names = [...source.matchAll(TEST_CLASS)].map((match) => match[1])
      return [file, names.filter((name) => !name.endsWith('TestCase'))]
    }),
  )
}

function git(...args) {
  return execFileSync('git', args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim()
}

function changeBase(since, owner) {
  if (since) {
    try {
      git('merge-base', '--is-ancestor', since, 'HEAD')
      return since
    } catch {
      console.error(`${since} is not under HEAD: comparing with ${owner}`)
    }
  }
  return git('merge-base', `origin/${owner}`, 'HEAD')
}

function main() {
  const { values } = parseArgs({
    options: {
      name: { type: 'string' },
      app: { type: 'string' },
      tests: { type: 'string' },
      owner: { type: 'string' },
      smoke: { type: 'string' },
      full: { type: 'string', default: '' },
      ask: { type: 'string', default: '' },
      since: { type: 'string', default: '' },
    },
  })
  const base = changeBase(values.since, values.owner)
  const plan = planTests({
    full: values.full === 'true',
    message: git('log', '-1', '--format=%B'),
    changed: git(
      'diff',
      '--name-only',
      base,
      'HEAD',
      '--',
      ...words(values.app),
      values.tests,
    ).split('\n'),
    asked: words(values.ask),
    smoke: words(values.smoke),
    classes: testClasses(values.tests),
  })
  console.log(`full=${plan.full}`)
  console.log(`scope=${plan.full ? 'full' : 'scoped'}`)
  console.log(`${values.name}=${plan.tests.join(' ')}`)
}

if (process.argv[1] === fileURLToPath(import.meta.url)) main()
