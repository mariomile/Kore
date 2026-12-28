// A pull request titled `fix` brings the check that would have caught the bug:
// a test, a rule, or a line in scripts/past-bugs. Where nothing can, its body
// says so on a line of its own: `No test: <why>`.
//
//   git diff --unified=0 <base> <head> | TITLE=… BODY=… node scripts/check-fix-guard.mjs
import { text } from 'node:stream/consumers'

const PRODUCT =
  /^(?:apps|packages|crates|plugins)\/.*\.(?:swift|tsx?|css|rs|mjs|json|ya?ml|toml|plist)$/
const CHECK =
  /(?:\.test\.\w+|Tests\/.*\.swift|Tests?\.swift|\/tests\/.*\.rs)$|^scripts\/check-|^eslint\.config\.|^fixtures\//
const LIST = /^scripts\/past-bugs\//

/** The files of a git diff, each with the lines it gains. */
function changesIn(diff) {
  return diff
    .split(/^(?=diff --git )/m)
    .filter((part) => part.startsWith('diff --git '))
    .map((part) => ({
      file: /^diff --git .* "?b\/(.*?)"?$/m.exec(part)?.[1] ?? '',
      added: part.split('\n').filter((line) => /^\+(?!\+\+ )/.test(line)),
    }))
}

function bringsCheck({ file, added }) {
  // Rust keeps its unit tests in the file they test.
  if (file.endsWith('.rs') && added.some((line) => /#\[test\]|\bassert_(?:eq|ne)!/.test(line)))
    return true
  // The bug's line may name a check that was already there.
  if (LIST.test(file)) return added.some((line) => !/\t(?:none\b|near )/.test(line))
  return CHECK.test(file) && added.length > 0
}

/** Why the pull request needs a check, or null. `diff` is git's. */
export function missingGuard({ title, body, diff }) {
  if (!/^fix(?:\([^)]*\))?: /.test(title)) return null
  const changes = changesIn(diff)
  if (changes.some(bringsCheck) || !changes.some(({ file }) => PRODUCT.test(file))) return null
  if (/^No test: \S.{9,}$/m.test(body.replaceAll('\r', ''))) return null
  return 'This fix has no check that would have caught the bug. Add a test or a rule (scripts/check-*), or say why nothing can on a line of the PR body: “No test: <why>”.'
}

if (process.argv[1] === import.meta.filename) {
  const { TITLE = '', BODY = '' } = process.env
  // Read as a stream: readFileSync(0, 'utf8') crashed node 24.24 on the runner
  // while it took in a diff of 2.7 MB.
  const reason = missingGuard({ title: TITLE, body: BODY, diff: await text(process.stdin) })
  if (reason !== null) {
    console.error(`::error::${reason}`)
    process.exitCode = 1
  }
}
