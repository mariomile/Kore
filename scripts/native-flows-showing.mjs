// Finds the end-to-end flows that show a source file, by the words both name:
// a flow looks for what a person reads or VoiceOver says, and the page spells it.

/** Words more classes than these name say nothing about one page. */
const RARE = 8

/** The words a source shows or looks for: its string literals, without what is filled in. */
function wordsShown(source) {
  const literals = source.replaceAll(/^\s*\/\/.*$/gm, '').matchAll(/"((?:[^"\\\n]|\\.)*)"/g)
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
  const looked = Object.entries(flows).map(([name, source]) => [name, wordsShown(source)])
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
    const uses = new RegExp(String.raw`\b(${types.join('|')})\b`)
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
