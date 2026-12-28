// Decides whether a release needs the full pass again, or only what changed
// since the last one: the fast lane of small changes, and a red or cut full
// pass that goes on from what it already proved.
//
//   node scripts/native-lane.mjs (--logs <folder> | --green <sha>) --name flows --app "<folders>" \
//     --tests <test folder> --smoke "<classes>"
//
// <folder> holds the log of each earlier full pass under HEAD as <sha>.log
// (scripts/native-full-passes.sh); --green names a commit whose full pass was
// green, for an app whose gate keeps no log. A change always counts from a full pass,
// never from a fast one, so small changes add up until they need the next.
// Prints `scope=fast` with the flows it owes, or `scope=full`.

import { execFileSync } from 'node:child_process'
import { existsSync, readdirSync, readFileSync } from 'node:fs'
import { basename, join } from 'node:path'
import { parseArgs } from 'node:util'

import { testClasses, testFiles, words } from './native-ci-plan.mjs'

/** Beyond these a change is a big one, whatever it touches. */
const MOST_FILES = 12
const MOST_LINES = 400
/** A change that so many flow classes show is no small one. */
const MOST_FLOWS = 40
/** Words more classes than these name say nothing about one page. */
const RARE = 8
/** Judged on a Release build of its own, never in a full pass. */
const APART = new Set(['AnimationUITests', 'AnimationTests', 'TypeTableSpeedTests'])

const TESTS_AND_CI =
  /\/(KoreMacUITests|KoreMacTests|KoreNativeUITests|KoreNativeTests|ci|bench)\/|\.md$/
const VERSION_LINE = /^\s*(MARKETING_VERSION|CURRENT_PROJECT_VERSION):/
const PICTURE = /\/(Resources\/\w+\.xcassets|WhatsNew)\//
/** The editor, sync, and the doors every note goes through. */
const SENSITIVE_PLACE = /\/(Editor|EditorCore|Sync|Move)\//
const SENSITIVE_FILE = new RegExp(
  [
    '^(VaultWatcher|MacSession|VaultSession|MarkdownStyler|ImageAtoms|OwnLines|EmbedSyntax|InlineFormat|TableEdit)$',
    '^(NoteEditor|Editor[A-Z]|Block[A-Z]|Selection|TableCells|SlashCommand)',
    'Caret',
  ].join('|'),
)
const TEXT_VIEW =
  /\b(NSTextView|UITextView|NSTextStorage|NSTextLayoutManager|NSTextContentStorage|NSTextLayoutFragment|NSLayoutManager)\b/
const WRITES =
  /\.write\(to|\b(removeItem|moveItem|copyItem|replaceItem\w*|trashItem|createFile|sqlite3_\w+)\(/

/** Why a changed file keeps the full pass, or null. */
function risk({ path, lines, source }) {
  if (SENSITIVE_PLACE.test(path) || SENSITIVE_FILE.test(basename(path, '.swift')))
    return 'the editor or sync'
  if (!path.endsWith('.swift')) return PICTURE.test(path) ? null : 'how the app is built'
  if (TEXT_VIEW.test(source)) return 'a text view'
  const written = path.includes('/Vault/') ? source : lines.join('\n')
  return WRITES.test(written) ? 'files on disk' : null
}

/**
 * The tests a release owes after a full pass that proved `passed`
 * ("Class/testName"). Each change is `{ path, lines, source }`: the lines that
 * came or went, and the whole file. `showing` gives the flow classes that show
 * a file, or null when none does. Answers `{ full: true, why }` for the full
 * pass, else `{ full: false, why, tests }`.
 */
export function chooseLane({ changes, passed, files, smoke, showing }) {
  const app = changes.filter(
    ({ path, lines }) =>
      !TESTS_AND_CI.test(path) &&
      !(path.endsWith('project.yml') && lines.every((line) => VERSION_LINE.test(line))),
  )
  for (const one of app) {
    const reason = risk(one)
    if (reason) return { full: true, why: `${basename(one.path)}: ${reason}` }
  }
  const code = app.filter(({ path }) => path.endsWith('.swift'))
  const lines = code.reduce((sum, one) => sum + one.lines.length, 0)
  if (code.length > MOST_FILES || lines > MOST_LINES) {
    return { full: true, why: `a big change: ${code.length} files, ${lines} lines` }
  }
  const classes = new Set(smoke)
  for (const { path } of code) {
    const flows = showing(
      path,
      code.map((one) => one.path),
    )
    if (!flows) return { full: true, why: `${basename(path)}: no flow shows it` }
    for (const flow of flows) classes.add(flow)
  }
  for (const { path } of changes) {
    for (const name of Object.keys(files[basename(path)] ?? {})) classes.add(name)
  }
  if (classes.size > MOST_FLOWS) {
    return { full: true, why: `a wide change: ${classes.size} flow classes show it` }
  }
  const unproved = [...everyTest(files)].filter((name) => {
    const [owner] = name.split('/')
    return !passed.has(name) && !classes.has(owner) && !APART.has(owner)
  })
  return {
    full: false,
    why: `${code.length} files, ${lines} lines, ${unproved.length} tests still to prove`,
    tests: [...classes, ...unproved].sort(),
  }
}

function everyTest(files) {
  return new Set(
    Object.values(files)
      .flatMap((held) => Object.entries(held))
      .flatMap(([name, methods]) => methods.map((method) => `${name}/${method}`)),
  )
}

/** The words a source shows or looks for: its string literals, without what is filled in. */
function wordsShown(source) {
  const literals = source.replace(/^\s*\/\/.*$/gm, '').matchAll(/"((?:[^"\\\n]|\\.)*)"/g)
  return new Set(
    [...literals]
      .flatMap((match) => match[1].split(/\\\([^)]*\)/))
      .map((piece) => piece.trim())
      .filter((piece) => piece.length >= 5 && /[a-z]/i.test(piece)),
  )
}

/**
 * The flow classes that show a source file: those that name words it shows.
 * A file with none asks the files that use its types, ring by ring: those that
 * changed with it when there are some, as a model changes with its page. Null
 * when no flow is found. `sources` and `flows` map a name to its Swift text.
 */
export function flowsShowing(path, sources, flows, changed = []) {
  const looked = Object.entries(flows)
    .filter(([name]) => !APART.has(name))
    .map(([name, source]) => [name, wordsShown(source)])
  const named = (word) => looked.filter(([, shown]) => shown.has(word)).map(([name]) => name)
  const seen = new Set([path])
  let ring = [path]
  while (ring.length > 0) {
    const found = ring
      .flatMap((file) => [...wordsShown(sources[file] ?? '')])
      .map(named)
      .filter((classes) => classes.length <= RARE)
      .flat()
    if (found.length > 0) return [...new Set(found)].sort()
    const types = ring.flatMap((file) => declared(sources[file] ?? ''))
    if (types.length === 0) return null
    const uses = new RegExp(`\\b(${types.join('|')})\\b`)
    const users = Object.keys(sources).filter((file) => !seen.has(file) && uses.test(sources[file]))
    const together = users.filter((file) => changed.includes(file))
    ring = together.length > 0 ? together : users
    for (const file of ring) seen.add(file)
  }
  return null
}

function declared(source) {
  return [...source.matchAll(/^\s*(?:[\w@]+ )*(?:struct|class|enum|actor|protocol) (\w+)/gm)].map(
    (match) => match[1],
  )
}

/** The tests of a target a log shows green or skipped on purpose, as "Class/testName". */
export function passedTests(log, target) {
  const last = new Map()
  const verdict = new RegExp(
    `Test Case '-\\[${target}\\.(\\w+) (\\w+)\\]' (passed|failed|skipped)`,
    'g',
  )
  for (const [, name, method, word] of log.matchAll(verdict)) last.set(`${name}/${method}`, word)
  return new Set([...last].filter(([, word]) => word !== 'failed').map(([name]) => name))
}

function git(...args) {
  return execFileSync('git', args, { encoding: 'utf8', maxBuffer: 1 << 28 })
}

/** What changed under the folders since a commit, uncommitted edits too, as chooseLane takes it. */
function changesSince(base, folders) {
  // One diff for all: CI's clone has no old files, and fetches them once for each command.
  const diff = git(
    '-c',
    'core.quotePath=false',
    'diff',
    '--no-renames',
    '-U0',
    base,
    '--',
    ...folders,
  )
  return diff
    .split(/^diff --git a\//m)
    .slice(1)
    .map((part) => {
      const path = part.slice(0, part.indexOf(' b/'))
      const lines = part.split('\n').filter((line) => /^[-+](?!\+\+ |-- )/.test(line))
      return {
        path,
        lines: lines.map((line) => line.slice(1)),
        source: textAt(base, path) + (existsSync(path) ? readFileSync(path, 'utf8') : ''),
      }
    })
}

function textAt(commit, path) {
  try {
    return execFileSync('git', ['show', `${commit}:${path}`], {
      encoding: 'utf8',
      maxBuffer: 1 << 28,
      stdio: ['ignore', 'pipe', 'ignore'],
    })
  } catch {
    return ''
  }
}

function swiftUnder(folders) {
  const paths = git('ls-files', '--', ...folders)
    .split('\n')
    .filter((path) => path.endsWith('.swift'))
  return Object.fromEntries(paths.map((path) => [path, readFileSync(path, 'utf8')]))
}

function main() {
  const { values } = parseArgs({
    options: {
      logs: { type: 'string' },
      green: { type: 'string' },
      name: { type: 'string' },
      app: { type: 'string' },
      tests: { type: 'string' },
      smoke: { type: 'string' },
    },
  })
  const folders = words(values.app)
  const files = testFiles(values.tests)
  const sources = Object.fromEntries(
    Object.entries(swiftUnder(folders)).filter(([path]) => !TESTS_AND_CI.test(path)),
  )
  const flows = Object.assign({}, ...Object.values(swiftUnder([values.tests])).map(classSources))
  const passes = values.green
    ? [{ base: values.green, passed: everyTest(files) }]
    : readdirSync(values.logs)
        .filter((name) => name.endsWith('.log'))
        .map((name) => ({
          base: basename(name, '.log'),
          passed: passedTests(
            readFileSync(join(values.logs, name), 'utf8'),
            basename(values.tests),
          ),
        }))
  const lanes = passes.map(({ base, passed }) => {
    const lane = chooseLane({
      changes: changesSince(base, [...folders, values.tests]),
      passed,
      files,
      smoke: words(values.smoke),
      showing: (path, changed) => flowsShowing(path, sources, flows, changed),
    })
    console.error(`since ${base}: ${lane.full ? 'full' : 'fast'}, ${lane.why}`)
    return lane
  })
  const best = lanes
    .filter((lane) => !lane.full)
    .sort((one, other) => one.tests.length - other.tests.length)[0]
  console.log('owed=true')
  console.log(`full=${!best}`)
  console.log(`scope=${best ? 'fast' : 'full'}`)
  console.log(`${values.name}=${best ? best.tests.join(' ') : ''}`)
}

/** Each test class of one file with its own part of the text. */
function classSources(source) {
  const names = Object.keys(testClasses(source))
  const starts = names.map((name) => source.search(new RegExp(`class ${name}\\b`)))
  return Object.fromEntries(
    names.map((name, position) => [name, source.slice(starts[position], starts[position + 1])]),
  )
}

if (process.argv[1] === import.meta.filename) main()
