// Every bug fixed so far has a line in scripts/past-bugs/*.tsv: the commit
// that fixed it, what would stop it today, and its subject. This script fails
// when such a guard is renamed, skipped or removed without its line, and when
// more than one bug in ten has no check of its own. Changes of taste,
// dependency updates and release plumbing are no bugs, and have no line; nor
// has a fix that was taken back, or whose code is gone.
//
//   node scripts/check-past-bugs.mjs
//
// A guard is one of:
//   <file>#<words>  a check in that file: a test's name, a rule, a CI step
//   near <file>     tests of the same code, none of them for this very bug
//   build           the compiler refuses it
//   none            nothing; say why after a colon where it helps
import { existsSync, readdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'

const LIST = 'scripts/past-bugs'
const LIMIT = 0.1

export function readList(text) {
  return text
    .split('\n')
    .map((line, index) => ({ line, number: index + 1 }))
    .filter(({ line }) => line !== '' && !line.startsWith('# '))
    .map(({ line, number }) => {
      const [commit, guard, subject] = line.split('\t')
      return { number, commit, guard, subject }
    })
}

/**
 * The variables a test asks for before it runs: without them it skips itself,
 * and passes. A Swift class's `setUp` and a `describe` count too.
 */
export function skipsWithout(text, name) {
  const lines = text.split('\n')
  const conditional = lines.flatMap((line) => {
    const asked = /(\w+)\.(?:skipIf|runIf)\(.*?process\.env\.(\w+)/.exec(line)
    return asked && (asked[1] === 'describe' || line.includes(name)) ? [asked[2]] : []
  })
  return [...conditional, ...swiftSkipsWithout(text, name)]
}

function swiftSkipsWithout(text, name) {
  const bodies = [...text.matchAll(/^( *)(?:.*\s)?func (\w+)\((?:.|\n)+?^\1\}/gm)]
  return bodies
    .filter(([, , title]) => title === name || title.startsWith('setUp'))
    .flatMap(([body]) => body.split('\n').filter((line) => line.includes('XCTSkip')))
    .flatMap((line) => [...line.matchAll(/\w+\["(\w+)"\]/g)].map(([, variable]) => variable))
}

/**
 * What is wrong with a bug's line, or null. `read` gives a file's text, or
 * null; `isSet` tells whether a workflow or a script names a variable.
 */
export function wrongLine({ commit, guard, subject }, read, isSet = () => true) {
  if (!/^[0-9a-f]{7,40}$/.test(commit ?? '') || !guard || !subject) {
    return 'needs a commit, a guard and a subject, with tabs between them'
  }
  if (guard === 'build' || /^none(?:: .+)?$/.test(guard)) return null
  const near = /^near (.+)$/.exec(guard)
  if (near) return read(near[1]) === null ? `${near[1]} is gone` : null
  const cut = guard.indexOf('#')
  if (cut < 1 || cut === guard.length - 1) return `“${guard}” is not a guard`
  const [file, words] = [guard.slice(0, cut), guard.slice(cut + 1)]
  const text = read(file)
  if (text === null) return `${file} is gone`
  const lines = text.split('\n').filter((line) => line.includes(words))
  if (lines.length === 0) return `${file} no longer has “${words}”`
  const asleep = (line) => /\.skip\b|\bxit\(|^\s*(?:\/\/|#(?!\[))/.test(line)
  if (lines.every(asleep)) return `${file} skips “${words}”`
  const unset = skipsWithout(text, words).find((name) => !isSet(name))
  return unset ? `“${words}” always skips: no workflow or script sets ${unset}` : null
}

export function countGuards(bugs) {
  const none = bugs.filter(({ guard }) => guard.startsWith('none')).length
  const near = bugs.filter(({ guard }) => guard.startsWith('near ')).length
  return { all: bugs.length, own: bugs.length - near - none, near, none }
}

/** The text of everything that can start a test: workflows and CI scripts. */
function startersText(root) {
  const folders = [
    '.github/workflows',
    'scripts',
    ...['ios-native', 'macos-native', 'native-core'].flatMap((app) => [
      `apps/${app}/ci`,
      `apps/${app}/scripts`,
    ]),
  ]
  return folders
    .map((folder) => join(root, folder))
    .filter((folder) => existsSync(folder))
    .flatMap((folder) =>
      readdirSync(folder)
        .filter((entry) => /(?<!\.test)\.(?:ya?ml|sh|py|mjs)$/.test(entry))
        .map((entry) => readFileSync(join(folder, entry), 'utf8')),
    )
    .join('\n')
}

function main() {
  const root = join(import.meta.dirname, '..')
  const texts = new Map()
  const read = (file) => {
    if (!texts.has(file)) {
      const path = join(root, file)
      texts.set(file, existsSync(path) ? readFileSync(path, 'utf8') : null)
    }
    return texts.get(file)
  }
  const starters = startersText(root)
  const isSet = (name) => starters.includes(name)
  const lists = readdirSync(join(root, LIST)).filter((entry) => entry.endsWith('.tsv'))
  for (const name of lists) {
    const bugs = readList(read(`${LIST}/${name}`))
    const wrong = bugs.flatMap((bug) => {
      const reason = wrongLine(bug, read, isSet)
      return reason === null
        ? []
        : [`${LIST}/${name}:${bug.number} ${reason} (${bug.subject ?? ''})`]
    })
    const { all, own, near, none } = countGuards(bugs.filter(({ guard }) => guard))
    const share = (count) => `${count} (${Math.round((100 * count) / all)}%)`
    console.log(
      `${name}: ${all} bugs, ${share(own)} with their own check, ${share(near)} near one, ${share(none)} with none`,
    )
    if (wrong.length > 0) {
      console.error(`${wrong.join('\n')}\nMove the line to what holds the bug now.`)
      process.exitCode = 1
    }
    if (near + none > all * LIMIT) {
      console.error(`${name}: at most ${LIMIT * 100}% of the bugs may have no check of their own.`)
      process.exitCode = 1
    }
  }
}

if (process.argv[1] === import.meta.filename) main()
