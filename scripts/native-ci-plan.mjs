// Decides which tests a Native build runs, so a feature branch waits only for
// the ones its change can break.
//
//   node scripts/native-ci-plan.mjs --name flows --app "<folders>" \
//     --tests <test folder> --owner <branch> --smoke "<classes>" \
//     [--full true] [--ask "<classes or Class/testName>"] [--since <sha>]
//
// Prints `owed=`, `full=`, `scope=` and `<name>=` lines for $GITHUB_OUTPUT. The change
// is HEAD against --since; without it, or when a force push dropped it, HEAD
// against its merge base with the owner branch, which must be fetched.

import { execFileSync } from 'node:child_process'
import { readdirSync, readFileSync } from 'node:fs'
import { basename, join } from 'node:path'
import { parseArgs } from 'node:util'

const TEST_CLASS = /^(?:@MainActor )?(?:final )?class (\w+)\s*:\s*\w*TestCase\b/gm
const TEST_METHOD = /\bfunc (test\w+)\(/g

/**
 * The tests one run owes: the smoke classes, the ones asked for, every class
 * of a test file that changed, and `FooTests`/`FooFlowUITests` for a changed
 * `Foo.swift`. A full run owes everything, with `tests` empty. `owed` is false
 * when nothing under the app's folders changed and nobody asked for a test.
 *
 * `files` maps each test file's name to its classes, and each class to its
 * test methods. Throws on a class or a method that does not exist: xcodebuild
 * would run nothing for it and still pass.
 */
export function planTests({ full, message, changed, asked, smoke, files }) {
  const known = new Set(
    Object.values(files)
      .flatMap((classes) => Object.entries(classes))
      .flatMap(([name, methods]) => [name, ...methods.map((method) => `${name}/${method}`)]),
  )
  const named = [...smoke, ...asked]
  const unknown = named.filter((name) => !known.has(name))
  if (unknown.length > 0) throw new Error(`no such test: ${unknown.join(', ')}`)
  if (full || message.includes('[full]')) return { owed: true, full: true, tests: [] }
  const touched = changed
    .filter((path) => path.endsWith('.swift'))
    .map((path) => basename(path))
    .flatMap((file) => {
      const stem = basename(file, '.swift')
      return [...Object.keys(files[file] ?? {}), `${stem}Tests`, `${stem}FlowUITests`]
    })
    .filter((name) => known.has(name))
  return {
    owed: asked.length > 0 || changed.some(Boolean),
    full: false,
    tests: [...new Set([...named, ...touched])].sort(),
  }
}

function words(text) {
  return text.split(/[\s,]+/).filter(Boolean)
}

/** The test classes of one Swift source, each with its test methods. */
export function testClasses(source) {
  const starts = [...source.matchAll(TEST_CLASS)]
  return Object.fromEntries(
    starts
      .map((start, position) => {
        const body = source.slice(start.index, starts[position + 1]?.index)
        return [start[1], [...body.matchAll(TEST_METHOD)].map((match) => match[1])]
      })
      .filter(([name]) => !name.endsWith('TestCase')),
  )
}

function testFiles(folder) {
  const names = readdirSync(folder).filter((name) => name.endsWith('.swift'))
  return Object.fromEntries(
    names.map((name) => [name, testClasses(readFileSync(join(folder, name), 'utf8'))]),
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
    files: testFiles(values.tests),
  })
  console.log(`owed=${plan.owed}`)
  console.log(`full=${plan.full}`)
  console.log(`scope=${plan.full ? 'full' : 'scoped'}`)
  console.log(`${values.name}=${plan.tests.join(' ')}`)
}

if (process.argv[1] === import.meta.filename) main()
