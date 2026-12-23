// Keeps layout in the Native apps' shared containers, where nothing is cut off.
//
// SwiftUI centres content that is wider than its container, so a panel with a
// plain `.frame(width:)`, or a `ScrollView` around a `VStack`, loses the start
// of every row when one row is too long. `panelWidth` and `PageScroll`
// (apps/ios-native/KoreNative/Design/LeadingEdge.swift) hold the leading edge.
// On the Mac a card takes its inset from its container too: `dialogCard`,
// `popoverCard` or `menuCard` (apps/macos-native/KoreMac/UI/Containers.swift).
//
//   node scripts/check-native-edges.mjs [folder ...]
import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'

const APPS = ['apps/ios-native/KoreNative', 'apps/macos-native/KoreMac']
const HOMES = [
  'apps/ios-native/KoreNative/Design/LeadingEdge.swift',
  'apps/macos-native/KoreMac/UI/Containers.swift',
]

// An explicit `alignment:` is a choice and passes. Narrower than this is an icon slot, a chip or a field, not a panel.
const PANEL = 200
const COLUMN = 400

const FRAME = /\.frame\((width|maxWidth): (\d+|width\b)([^()]*)\)/g
const PLAIN_SCROLL = /\bScrollView(?:\(\.vertical\))? \{\s*VStack\b/g

const OWN_INSET = /\.padding\((?:\d+|MacTokens\.space\d)\)\s*\.panelWidth\(\d/g

/** Every spot in `source` that can lose its leading edge, as `{ line, use }`. */
export function looseEdges(text) {
  const source = text.replaceAll(/\/\/[^\n]*/g, (comment) => ' '.repeat(comment.length))
  const found = []
  const add = (index, use) => {
    found.push({ line: source.slice(0, index).split('\n').length, use })
  }
  for (const match of source.matchAll(FRAME)) {
    const [, kind, size, rest] = match
    const low = /height: (\d+|\w+)/i.exec(rest)
    if (
      /alignment: \.(?:\w*[lL]eading|center|\w*[tT]railing)\b/.test(rest) ||
      (low && !(Number(low[1]) >= PANEL))
    )
      continue
    if (size !== 'width' && Number(size) < (kind === 'width' ? PANEL : COLUMN)) continue
    add(match.index, kind === 'width' ? 'panelWidth(_:)' : 'panelWidth(upTo:)')
  }
  for (const match of source.matchAll(PLAIN_SCROLL)) add(match.index, 'PageScroll')
  for (const match of source.matchAll(OWN_INSET)) {
    add(match.index, 'dialogCard, popoverCard or menuCard')
  }
  return found
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const folders = process.argv.slice(2)
  const files = execFileSync('git', ['ls-files', '--', ...(folders.length > 0 ? folders : APPS)], {
    encoding: 'utf8',
  })
    .split('\n')
    .filter((file) => file.endsWith('.swift') && !HOMES.includes(file))
  const loose = files.flatMap((file) =>
    looseEdges(readFileSync(file, 'utf8')).map(({ line, use }) => `${file}:${line}: use ${use}`),
  )
  if (loose.length > 0) {
    console.error(
      `${loose.join('\n')}\n\nA shared container owns width, inset and leading edge: content too wide for a plain one is cut on its left side.`,
    )
    process.exit(1)
  }
  console.log(`check-native-edges: ${files.length} files keep their leading edge.`)
}
