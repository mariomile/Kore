// Decides which tests a Native build runs, so a feature branch waits only for
// the ones its change can break.
//
//   node scripts/native-ci-plan.mjs --name flows --app "<folders>" \
//     --tests <test folder> --owner <branch> --smoke "<classes>" \
//     [--full true] [--ask "<classes or Class/testName>"] [--since "<shas>"]
//
// Prints `owed=`, `full=`, `scope=` and `<name>=` lines for $GITHUB_OUTPUT. The change
// is HEAD against the first --since commit under it; without one, or when a
// force push dropped them, HEAD against the nearest version it was cut from:
// the owner branch, or `<owner>-next`, the coming one, whose own changes its
// full pass tests.

import { execFileSync } from 'node:child_process'
import { readdirSync, readFileSync } from 'node:fs'
import { basename, join } from 'node:path'
import { parseArgs } from 'node:util'

const TEST_CLASS = /^(?:@MainActor )?(?:final )?class (\w+)\s*:\s*\w*TestCase\b/gm
const TEST_METHOD = /\bfunc (test\w+)\(/g

/**
 * The tests one run owes: the smoke classes, the ones asked for, every class
 * of a test file that changed, and `FooTests`/`FooFlowUITests` for a changed
 * `Foo.swift`. A full run, by the caller or by [full] in a commit that changes
 * the app, owes everything, with `tests` empty. `owed` is false when only
 * Markdown, or nothing, changed under the app's folders and nobody asked for a
 * test. `changed` is null when no commit tells what changed: that run is owed.
 *
 * `files` maps each test file's name to its classes, and each class to its
 * test methods. Throws on a class or a method that does not exist.
 */
export function planTests({ full, message, changed, asked, smoke, files }) {
  const named = [...smoke, ...asked]
  const known = checkNames(named, files)
  const owed =
    full || asked.length > 0 || !changed || changed.some((path) => path && !path.endsWith('.md'))
  if (full || (owed && message.includes('[full]'))) return { owed, full: true, tests: [] }
  const touched = (changed ?? [])
    .filter((path) => path.endsWith('.swift'))
    .map((path) => basename(path))
    .flatMap((file) => {
      const stem = basename(file, '.swift')
      return [...Object.keys(files[file] ?? {}), `${stem}Tests`, `${stem}FlowUITests`]
    })
    .filter((name) => known.has(name))
  return {
    owed,
    full: false,
    tests: [...new Set([...named, ...touched])].sort(),
  }
}

/** A list as the workflows pass it: names split by spaces, commas or lines. */
export function words(text) {
  return text.split(/[\s,]+/).filter(Boolean)
}

/** The test classes of one Swift source, each with its own part of the text. */
export function classBodies(source) {
  const starts = [...source.matchAll(TEST_CLASS)]
  return Object.fromEntries(
    starts
      .map((start, position) => [start[1], source.slice(start.index, starts[position + 1]?.index)])
      .filter(([name]) => !name.endsWith('TestCase')),
  )
}

/** The test classes of one Swift source, each with its test methods. */
export function testClasses(source) {
  return Object.fromEntries(
    Object.entries(classBodies(source)).map(([name, body]) => [
      name,
      [...body.matchAll(TEST_METHOD)].map((match) => match[1]),
    ]),
  )
}

/** Every test of `files` as "Class/testName", class by class. */
export function testNames(files) {
  return Object.values(files)
    .flatMap((classes) => Object.entries(classes))
    .flatMap(([name, methods]) => methods.map((method) => `${name}/${method}`))
}

/** Throws on a class or a test that does not exist: xcodebuild would run nothing for it and still pass. */
export function checkNames(names, files) {
  const known = new Set([...Object.values(files).flatMap(Object.keys), ...testNames(files)])
  const unknown = names.filter((name) => !known.has(name))
  if (unknown.length > 0) throw new Error(`no such test: ${unknown.join(', ')}`)
  return known
}

/** Each test file of a folder with its classes. */
export function testFiles(folder) {
  const names = readdirSync(folder).filter((name) => name.endsWith('.swift'))
  return Object.fromEntries(
    names.map((name) => [name, testClasses(readFileSync(join(folder, name), 'utf8'))]),
  )
}

function git(...args) {
  return execFileSync('git', args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim()
}

/** The commit HEAD's change starts from, or null when HEAD is all there is to compare with. */
export function changeBase(since, owner, run = git) {
  for (const commit of since) {
    try {
      run('merge-base', '--is-ancestor', commit, 'HEAD')
      return commit
    } catch {
      console.error(`${commit} is not under HEAD`)
    }
  }
  const base = nearestBase([`origin/${owner}`, `origin/${owner}-next`], run)
  return base === run('rev-parse', 'HEAD') ? null : base
}

/**
 * The merge base HEAD left last. A branch that HEAD is still part of does not
 * count while another one does: against itself no change would show.
 */
export function nearestBase(branches, run = git) {
  const head = run('rev-parse', 'HEAD')
  const bases = branches
    .filter((branch) => run('for-each-ref', `refs/remotes/${branch}`))
    .map((branch) => run('merge-base', branch, 'HEAD'))
  const left = bases.filter((base) => base !== head)
  const distance = (base) => Number(run('rev-list', '--count', `${base}..HEAD`))
  return (left.length > 0 ? left : bases).sort((one, other) => distance(one) - distance(other))[0]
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
  const base = changeBase(words(values.since), values.owner)
  const folders = [...words(values.app), values.tests]
  const plan = planTests({
    full: values.full === 'true',
    message: git('log', '-1', '--format=%B'),
    changed: base && git('diff', '--name-only', base, 'HEAD', '--', ...folders).split('\n'),
    asked: words(values.ask),
    smoke: words(values.smoke),
    files: testFiles(values.tests),
  })
  console.log(`owed=${plan.owed}`)
  console.log(`full=${plan.full}`)
  console.log(`scope=${plan.full ? 'full' : 'scoped'}`)
  console.log(`${values.name}=${plan.tests.join(' ')}`)
}

if (process.argv[1] === import.meta.filename) main()
