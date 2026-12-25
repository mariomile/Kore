// Keeps taps, clicks and the pointer reaching what a person sees.
//
// - A hairline, ring or tint in an `.overlay` lies over the controls under it
//   and can take their taps. `.decoration`
//   (apps/ios-native/KoreNative/Design/Decoration.swift) lets them through.
// - On macOS 27.3 SwiftUI's `.onHover` never fires in a page, which has a
//   hosting view of its own. `.onPointer`
//   (apps/macos-native/KoreMac/UI/PointerCover.swift) does.
//
//   node scripts/check-native-pointer.mjs [--fix] [folder ...]
//
// `--fix` turns what it finds into the right call.
import { execFileSync } from 'node:child_process'
import { readFileSync, writeFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'

const APPS = ['apps/ios-native/KoreNative', 'apps/macos-native/KoreMac']
const HOME = 'apps/ios-native/KoreNative/Design/Decoration.swift'

const MAC = 'apps/macos-native/KoreMac/'
/** The sidebar, the tab strip, Settings and the dialogs: outside every page, where `.onHover` works. */
const OUTSIDE_PAGES = new Set(
  [
    'AgentApprovalDialog',
    'AppearanceSettings',
    'AudioMemoButton',
    'SettingsAgents',
    'SettingsBlocks',
    'SettingsControls',
    'SettingsLook',
    'SettingsMore',
    'SettingsSheet',
    'SettingsSync',
    'Sidebar',
    'SidebarShelves',
    'SidebarTabs',
    'TabStrip',
    'TypeEditor',
    'TypeEditorParts',
    'UpdateCard',
    'WritingSettings',
  ].map((name) => `${MAC}UI/${name}.swift`),
)

const DRAWS =
  /\.stroke(?:Border)?\(|^[({]\s*(?:Rectangle|Capsule|Circle|RoundedRectangle)\(|\.fill\(/
const ACTS = /\bButton\b|\.onTapGesture|\.gesture\(|\bText\(|\bIcon\w*\(|\ballowsHitTesting\(/
const PAIRS = { '(': ')', '{': '}' }

function uncommented(source) {
  return source.replaceAll(/\/\/[^\n]*/g, (comment) => ' '.repeat(comment.length))
}

function lineAt(source, index) {
  return source.slice(0, index).split('\n').length
}

/** `source` from its bracket at `start` to the one that closes it. */
function enclosed(source, start) {
  const open = source[start]
  let depth = 0
  for (let index = start; index < source.length; index += 1) {
    if (source[index] === open) depth += 1
    if (source[index] === PAIRS[open] && (depth -= 1) === 0) return source.slice(start, index + 1)
  }
  return source.slice(start)
}

/** The lines of the overlays that only draw and still take hits. */
export function solidDrawings(text) {
  const source = uncommented(text)
  return [...source.matchAll(/\.overlay\s*(?=[({])/g)].flatMap((match) => {
    const start = match.index + match[0].length
    let body = enclosed(source, start)
    const trailing = /^\s*(?=\{)/.exec(source.slice(start + body.length))
    if (source[start] === '(' && trailing) {
      body = enclosed(source, start + body.length + trailing[0].length)
    }
    return DRAWS.test(body) && !ACTS.test(body) ? [lineAt(source, match.index)] : []
  })
}

/** The lines of `file` that listen for a hover a page never gets. */
export function deafHovers(file, text) {
  if (!file.startsWith(MAC) || OUTSIDE_PAGES.has(file)) return []
  const source = uncommented(text)
  return [...source.matchAll(/\.onHover \{ (?:\w+ in|\$?\w+ =)/g)].map((match) =>
    lineAt(source, match.index),
  )
}

/** `file`'s text with every drawing let through and every deaf hover hearing. */
export function repaired(file, text) {
  const lines = text.split('\n')
  for (const line of solidDrawings(text)) {
    lines[line - 1] = lines[line - 1].replace(/\.overlay\b/, '.decoration')
  }
  for (const line of deafHovers(file, text)) {
    lines[line - 1] = lines[line - 1].replace('.onHover', '.onPointer')
  }
  return lines.join('\n')
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const folders = process.argv.slice(2).filter((argument) => argument !== '--fix')
  const fixes = process.argv.includes('--fix')
  const files = execFileSync('git', ['ls-files', '--', ...(folders.length > 0 ? folders : APPS)], {
    encoding: 'utf8',
  })
    .split('\n')
    .filter((file) => file.endsWith('.swift') && file !== HOME)
  const found = files.flatMap((file) => {
    let source = readFileSync(file, 'utf8')
    if (fixes) {
      const next = repaired(file, source)
      if (next !== source) writeFileSync(file, next)
      source = next
    }
    return [
      ...solidDrawings(source).map((line) => `${file}:${line}: use .decoration`),
      ...deafHovers(file, source).map((line) => `${file}:${line}: use .onPointer`),
    ]
  })
  if (found.length > 0) {
    console.error(
      `${found.join('\n')}\n\nA drawing over a control takes its taps in .overlay, and a page never hears .onHover.`,
    )
    process.exit(1)
  }
  console.log(`check-native-pointer: ${files.length} files let taps and the pointer through.`)
}
