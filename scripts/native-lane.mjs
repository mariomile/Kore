// Decides whether a release needs the full pass again, or only what changed
// since the last one: the fast lane of small changes, and a red or cut full
// pass that goes on from what it already proved.
//
//   node scripts/native-lane.mjs (--logs <folder> | --green <sha>) --name flows --app "<folders>" \
//     --tests <test folder> --smoke "<classes>" [--apart "<classes>"] \
//     [--machines <how many share a full pass's flows>]
//
// <folder> holds the log of each earlier full pass under HEAD as <sha>.log
// (scripts/native-full-passes.sh); --green names a commit whose gate was
// green, so nothing is left to prove. A change always counts from a full pass,
// never from a fast one, so small changes add up until they need the next.
// Prints `scope=fast` with the flows it owes, or `scope=full`, and with
// --machines the job matrix (planParts).

import { execFileSync } from 'node:child_process'
import { existsSync, readdirSync, readFileSync } from 'node:fs'
import { basename, join } from 'node:path'
import { parseArgs } from 'node:util'

import {
  checkNames,
  classBodies,
  planParts,
  testFiles,
  testNames,
  words,
} from './native-ci-plan.mjs'
import { flowsShowing } from './native-flows-showing.mjs'

/** Beyond these a change is a big one, whatever it touches. */
const MOST_FILES = 12
const MOST_LINES = 400
/** A change that so many flow classes show is no small one. */
const MOST_FLOWS = 40

const TESTS_AND_CI =
  /\/(?:KoreMacUITests|KoreMacTests|KoreNativeUITests|KoreNativeTests|bench)\/|\/ci\/(?!bundle-|master-source|generate)|\/(?:CHANGELOG|README)\.md$/
const VERSION_LINE = /^\s*(?:MARKETING_VERSION|CURRENT_PROJECT_VERSION):/
const PICTURE = /\.imageset\/|\/WhatsNew\//
/** The editor, sync, and the doors every note goes through. */
const SENSITIVE_PLACE = /\/(?:Editor|EditorCore|Sync|Move|Index)\//
const SENSITIVE_FILE = new RegExp(
  [
    'Sync|Cloud|Write|Save|Store|Session|Watch|Frontmatter|Rename|Respelling|Conversion|Move|Caret',
    '^Vault(?:Files|Path)?$|^(?:NotePage|NoteScreen|NoteEdit|NoteText|NoteFiles|MarkdownStyler|ImageAtoms|OwnLines|EmbedSyntax|InlineFormat)',
    '^(?:Editor[A-Z]|Block[A-Z]|Selection|Table|SlashCommand|TypingRules)',
  ].join('|'),
)
const TEXT_VIEW =
  /\b(?:NSTextView|UITextView|NSTextStorage|NSTextLayoutManager|NSTextContentStorage|NSTextLayoutFragment|NSLayoutManager)\b/
const WRITES =
  /\.write\(to|\b(?:removeItem|moveItem|copyItem|replaceItem\w*|trashItem|createFile|sqlite3_\w+)\(/

/** A picture's file in its set: the app finds it by that name in any catalog. */
function picture(path) {
  return path.split('/').slice(-2).join('/')
}

/** Why a changed file keeps the full pass, or null. */
function risk({ path, source, gone }) {
  if (SENSITIVE_PLACE.test(path) || SENSITIVE_FILE.test(basename(path, '.swift'))) {
    return 'the editor, sync or the vault'
  }
  if (gone) return 'it went away'
  if (!path.endsWith('.swift')) return PICTURE.test(path) ? null : 'how the app is built'
  if (TEXT_VIEW.test(source)) return 'a text view'
  return WRITES.test(source) ? 'files on disk' : null
}

/**
 * The tests a release owes after a full pass that proved `passed`
 * ("Class/testName"); what is `red` in the newest pass that ran it is owed even if
 * an older one proved it. Each change is `{ path, lines, source, gone }`: the
 * lines that came or went, the whole file, and whether it was deleted. `showing` gives the flow classes that show
 * a file, or null when none does; `apart` are the classes with a run of their
 * own. Answers `{ full: true, why }` for the full
 * pass, else `{ full: false, why, tests }`.
 */
export function chooseLane({
  changes,
  passed,
  red = new Set(),
  files,
  smoke,
  showing,
  apart = [],
}) {
  checkNames([...smoke, ...apart], files)
  const app = changes.filter(
    ({ path, lines }) =>
      !TESTS_AND_CI.test(path) &&
      !(path.endsWith('project.yml') && lines.every((line) => VERSION_LINE.test(line))),
  )
  const kept = new Set(app.filter((one) => !one.gone).map((one) => picture(one.path)))
  for (const one of app) {
    if (one.gone && PICTURE.test(one.path) && kept.has(picture(one.path))) continue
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
  const unproved = testNames(files).filter((name) => {
    const [owner] = name.split('/')
    return (red.has(name) || !passed.has(name)) && !classes.has(owner) && !apart.includes(owner)
  })
  return {
    full: false,
    why: `${code.length} files, ${lines} lines, ${unproved.length} tests still to prove`,
    tests: [...classes, ...unproved].sort(),
  }
}

/**
 * The last word of a log on each test of a target, as "Class/testName": passed,
 * failed, skipped, or started when the run ended inside it.
 */
export function verdicts(log, target) {
  const said = new RegExp(
    String.raw`Test Case '-\[${target}\.(\w+) (\w+)\]' (started|passed|failed|skipped)`,
    'g',
  )
  return new Map(
    [...log.matchAll(said)].map(([, name, method, word]) => [`${name}/${method}`, word]),
  )
}

/** The tests a pass proved: green, or skipped on purpose. */
export function proved(pass) {
  return new Set([...pass].filter(([, word]) => isGreen(word)).map(([name]) => name))
}

/** The tests not green in the newest of `passes` that ran them, newest first. */
export function redTests(passes) {
  const newest = new Map(passes.toReversed().flatMap((pass) => [...pass]))
  return new Set([...newest].filter(([, word]) => !isGreen(word)).map(([name]) => name))
}

function isGreen(word) {
  return word === 'passed' || word === 'skipped'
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
    '--no-ext-diff',
    '-U0',
    '--src-prefix=a/',
    '--dst-prefix=b/',
    base,
    '--',
    ...folders,
  )
  return diff
    .split(/^diff --git a\//m)
    .slice(1)
    .map((part) => {
      const path = part.slice(0, part.indexOf(' b/'))
      const gone = !existsSync(path)
      const lines = part.split('\n').filter((line) => /^[-+](?!\+\+ |-- )/.test(line))
      return {
        path,
        lines: lines.map((line) => line.slice(1)),
        source: textAt(base, path) + (gone ? '' : readFileSync(path, 'utf8')),
        gone,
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

/** The full passes a folder holds, the one nearest to HEAD first. */
function passesIn(folder, target) {
  return readdirSync(folder)
    .filter((name) => name.endsWith('.log'))
    .map((name) => {
      const base = basename(name, '.log')
      return {
        base,
        said: verdicts(readFileSync(join(folder, name), 'utf8'), target),
        behind: Number(git('rev-list', '--count', `${base}..HEAD`)),
      }
    })
    .sort((one, other) => one.behind - other.behind)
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
      apart: { type: 'string', default: '' },
      machines: { type: 'string', default: '' },
    },
  })
  const folders = words(values.app)
  const files = testFiles(values.tests)
  const sources = Object.fromEntries(
    Object.entries(swiftUnder(folders)).filter(([path]) => !TESTS_AND_CI.test(path)),
  )
  const flows = Object.assign({}, ...Object.values(swiftUnder([values.tests])).map(classBodies))
  const apart = words(values.apart).filter((name) => !name.includes('/'))
  for (const name of apart) delete flows[name]
  const passes = values.green
    ? [{ base: values.green, said: new Map(testNames(files).map((name) => [name, 'passed'])) }]
    : passesIn(values.logs, basename(values.tests))
  const red = redTests(passes.map(({ said }) => said))
  const lanes = passes.map(({ base, said }) => {
    const lane = chooseLane({
      changes: changesSince(base, [...folders, values.tests]),
      passed: proved(said),
      red,
      files,
      smoke: words(values.smoke),
      apart,
      showing: (path, changed) => flowsShowing(path, sources, flows, changed),
    })
    console.error(`since ${base}: ${lane.full ? 'full' : 'fast'}, ${lane.why}`)
    return lane
  })
  const best = lanes
    .filter((lane) => !lane.full)
    .sort((one, other) => one.tests.length - other.tests.length)[0]
  const scope = best ? 'fast' : 'full'
  const tests = best?.tests ?? []
  console.log('owed=true')
  console.log(`full=${!best}`)
  console.log(`scope=${scope}`)
  console.log(`${values.name}=${tests.join(' ')}`)
  if (!values.machines) return
  const target = basename(values.tests)
  const machines = Number(values.machines)
  console.log(`parts=${JSON.stringify(planParts({ scope, tests }, { target, files, machines }))}`)
}

if (process.argv[1] === import.meta.filename) main()
