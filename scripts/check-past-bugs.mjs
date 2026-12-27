// Every bug fixed so far has a line in scripts/past-bugs/*.tsv: the commit
// that fixed it, what would stop it today, and its subject. This script fails
// when such a guard is renamed, skipped or removed without its line, and when
// more than one bug in ten has no check of its own. Changes of taste,
// dependency updates and release plumbing are no bugs, and have no line.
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

/** What is wrong with a bug's line, or null. `read` gives a file's text, or null. */
export function wrongLine({ commit, guard, subject }, read) {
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
  return lines.every(asleep) ? `${file} skips “${words}”` : null
}

export function countGuards(bugs) {
  const none = bugs.filter(({ guard }) => guard.startsWith('none')).length
  const near = bugs.filter(({ guard }) => guard.startsWith('near ')).length
  return { all: bugs.length, own: bugs.length - near - none, near, none }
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
  const lists = readdirSync(join(root, LIST)).filter((entry) => entry.endsWith('.tsv'))
  for (const name of lists) {
    const bugs = readList(read(`${LIST}/${name}`))
    const wrong = bugs.flatMap((bug) => {
      const reason = wrongLine(bug, read)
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
