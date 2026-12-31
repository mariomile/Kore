// Rules for Kore Native's Swift, each from bugs that came back in another file.
//
// Where a rule is already broken, native-rules-baseline.json holds how many
// times per file. A file with more fails, and so does one with fewer until the
// baseline is lowered with it: what is mended can't come back.
//
//   node scripts/check-native-rules.mjs [--update]
//
// `--update` lowers the baseline to what is left; it never raises it. Code moved
// to another file takes its count along by hand.
import { execFileSync } from 'node:child_process'
import { readFileSync, writeFileSync } from 'node:fs'
import { basename } from 'node:path'
import { pathToFileURL } from 'node:url'

const APPS = ['apps/ios-native/KoreNative', 'apps/macos-native/KoreMac']
const BASELINE = new URL('./native-rules-baseline.json', import.meta.url)

/** Every index where `pattern` matches `code`. */
function matches(pattern) {
  return (code) => [...code.matchAll(pattern)].map((match) => match.index)
}

/** The index after the brace that closes the one at `open`. */
function closing(code, open) {
  let depth = 0
  for (let index = open; index < code.length; index += 1) {
    if (code[index] === '{') depth += 1
    if (code[index] === '}') depth -= 1
    if (depth === 0) return index + 1
  }
  return code.length
}

/**
 * State set from an answer in a `.task(id:)` that never asks, once it has it,
 * whether a newer run took its place. Only `.task(id:)`: in an `.onChange` the
 * same race hides behind a stored task, which text alone can't follow.
 */
function lateAnswers(code) {
  const found = []
  for (const task of code.matchAll(/\.task\(id:[^\n]*\{/g)) {
    const open = task.index + task[0].length - 1
    const body = code.slice(open, closing(code, open))
    const answer = /\bawait\b/.exec(body)
    if (!answer) continue
    const line = body.slice(0, answer.index).split('\n').at(-1) ?? ''
    // A sleep that says it was cut short has asked.
    if (
      /\(try\? $/.test(line) &&
      /^await Task\.sleep\([^\n]*\) != nil else/.test(body.slice(answer.index))
    ) {
      continue
    }
    // What a closure given to the awaited call sets is that call's to guard.
    const given = /^await [^\n]*\{ \w+ in(?=\n)/.exec(body.slice(answer.index))
    const from = given ? closing(body, answer.index + given[0].lastIndexOf('{')) : answer.index
    const after = body.slice(from)
    const sets = /^[ \t]*(?:self\.)?[a-z]\w*(?:\.\w+)* = /m
    const direct = /(?:^|[{;])\s*(?:self\.)?[a-z]\w*(?:\.\w+)* = [^=]*$/.test(line)
    if ((direct || sets.test(after)) && !/isCancelled|checkCancellation/.test(after)) {
      found.push(task.index)
    }
  }
  return found
}

/** The modifiers chained from `start` on, each on a line of its own. */
function modifiers(code, start) {
  let depth = 0
  let end = start
  for (const line of code.slice(start).split('\n')) {
    if (depth === 0 && end > start && !/^\s*\./.test(line) && line.trim() !== '') break
    for (const mark of line) {
      if (mark === '{' || mark === '(') depth += 1
      if (mark === '}' || mark === ')') depth -= 1
      if (depth < 0) return code.slice(start, end + line.length)
    }
    end += line.length + 1
  }
  return code.slice(start, end)
}

/** Whether the closure that ends right before `index` is a `Menu`'s items. */
function endsMenu(code, index) {
  let depth = 0
  for (let at = code.lastIndexOf('}', index); at >= 0; at -= 1) {
    if (code[at] === '}') depth += 1
    if (code[at] === '{') depth -= 1
    if (depth === 0) return /\bMenu\s*$/.test(code.slice(0, at))
  }
  return false
}

/**
 * A button or a menu whose whole label is an icon that VoiceOver can't name.
 * A Mac menu is left out of what VoiceOver reads when its label says nothing,
 * whatever name the menu itself has: there the icon speaks.
 */
function namelessIcons(code) {
  const found = []
  for (const label of code.matchAll(/\blabel: \{\s*KoreIcon\(/g)) {
    const open = label.index + label[0].indexOf('{')
    const end = closing(code, open)
    const body = code.slice(open, end)
    if (/\bspoken:|\bText\(|\bLabel\(|accessibilityLabel/.test(body)) continue
    const named = modifiers(code, end)
    if (/accessibilityHidden/.test(named)) continue
    const isMacMenu = /\.iconHelp\(/.test(named) && endsMenu(code, label.index)
    if (!isMacMenu && /accessibilityLabel|\.iconHelp\(/.test(named)) continue
    found.push(label.index)
  }
  return found
}

/** Two answers given back as tuples from one task of a group. */
function taskTuples(code) {
  const found = []
  for (const task of code.matchAll(/\baddTask(?:\([^\n)]*\))? \{/g)) {
    const open = task.index + task[0].length - 1
    const body = code.slice(open, closing(code, open))
    if ((body.match(/\breturn \(\w+, /g) ?? []).length > 1) found.push(task.index)
  }
  return found
}

/** A list whose block and modifiers never take the app's own look. */
function bareLists(code) {
  const found = []
  for (const list of code.matchAll(/(?<=^\s*(?:return )?)(?:List|Form)(?:\([^\n]*\))? \{/gm)) {
    const end = closing(code, list.index + list[0].length - 1)
    if (!/\.koreList\(\)/.test(modifiers(code, end))) found.push(list.index)
  }
  return found
}

/** A long-press preview that never gets the vault: it is hosted outside the page. */
function storelessPreviews(code) {
  return [...code.matchAll(/\bpreview: \{/g)]
    .filter((match) => {
      const open = match.index + match[0].length - 1
      return !/\bstore\b/.test(code.slice(open, closing(code, open)))
    })
    .map((match) => match.index)
}

/** A hidden field on the iPhone whose text iOS offers to save. */
function savedSecrets(code) {
  return [...code.matchAll(/\bSecureField\(/g)]
    .filter((match) => !/\.secretField\(\)/.test(modifiers(code, match.index)))
    .map((match) => match.index)
}

/** The names of the classes that `sources` declare. */
export function classNames(sources) {
  return new Set(
    sources.flatMap((source) =>
      [...withoutComments(source).matchAll(/^[ \t]*(?:@?\w+ )*class ([A-Z]\w*)/gm)].map(
        ([, name]) => name,
      ),
    ),
  )
}

/** Apple's own classes; of its frameworks' names, only these few are values. */
const APPLE_CLASS =
  /^(?:UI|CA|NS|AV|WK)(?!Range$|EdgeInsets$|Offset$|Rect|Transform3D$|\w*(?:State|Style|Mode)$)[A-Z]\w*$/

/** Whether an optional of `type` is nil when its bytes are zeros: a reference is, a value is not. */
function isNilAtZero(type, classes) {
  return (
    type.includes('->') ||
    /^(?:\[|\(?any )|^(?:String|AnyCancellable|(?:Array|Set|Dictionary|Task)<.*>)$/.test(type) ||
    APPLE_CLASS.test(type) ||
    classes.has(type)
  )
}

/** Whether zeros read as the value written after the `=`: an enum's first case is one. */
function isZero(value, type, code) {
  if (/^(?:nil|false|0|0\.0|\w*\.zero)$/.test(value)) return true
  const [, owner = type, name] = /^([A-Z]\w*)?\.(\w+)$/.exec(value) ?? []
  const first = new RegExp(String.raw`\benum ${owner}\b[^{]*\{\s*case (\w+)\b(?!\()`).exec(code)
  return name !== undefined && first?.[1] === name
}

/** Stored values that don't begin as written, in the classes whose initializer leaves them zeroed. */
function zeroedValues(code, classes) {
  const start = /^(?:final )?class (?:NoteTextView|HistoryTextView)\b[^\n]*\{/m.exec(code)
  if (!start) return []
  const open = start.index + start[0].length - 1
  const body = code.slice(open, closing(code, open))
  const values =
    /^ {4}((?:@?\w+(?:\(set\))? )*)(?:var|let) \w+(?:: ([^={\n]+?))?(?: = ([^\n]+?))?[ \t]*(?:$|\{(?=\s*(?:did|will)Set\b))/gm
  return [...body.matchAll(values)]
    .filter(([, words, type = '', value]) => {
      if (/\b(?:static|weak)\b/.test(words)) return false
      // A lazy value is kept as an optional of its type.
      if (/\blazy\b/.test(words)) {
        return !isNilAtZero(type || (/^[A-Z]\w*(?=\()/.exec(value)?.[0] ?? ''), classes)
      }
      if (value !== undefined && !isZero(value, type, code)) return true
      return type.endsWith('?') && !isNilAtZero(type.slice(0, -1), classes)
    })
    .map((match) => open + match.index)
}

/** Writes into a text view's storage that Undo is told nothing of. */
function lostUndos(code) {
  return [...code.matchAll(/\btextStorage\??\.replaceCharacters\(/g)]
    .map((match) => match.index)
    .filter((index) => {
      const before = code.slice(0, index).split('\n').slice(-3).join('\n')
      const after = code.slice(index).split('\n').slice(0, 5).join('\n')
      return (
        !/\bshouldChangeText\(/.test(before) && !/\bundoManager\?\.removeAllActions\(\)/.test(after)
      )
    })
}

/** A note's text kept before a closure that runs later, and used in it as if nothing was typed since. */
function staleTexts(code) {
  const found = []
  for (const kept of code.matchAll(
    /^( *)let (\w+) = [\w.?]*\btextStorage\??\.string(?: as NSString)?$/gm,
  )) {
    const [line, indent, name] = kept
    const scope = code.slice(kept.index + line.length)
    const end = scope.search(new RegExp(String.raw`^ {0,${Math.max(indent.length - 1, 0)}}\}`, 'm'))
    const rest = end < 0 ? scope : scope.slice(0, end)
    for (const later of rest.matchAll(/\{\s*\[(?:weak|unowned)\b/g)) {
      const body = rest.slice(later.index, closing(rest, later.index))
      const compared = new RegExp(String.raw`==\s*${name}\b`).test(body)
      if (!compared && new RegExp(String.raw`\b${name}\b(?!:)`).test(body)) {
        found.push(kept.index + indent.length)
        break
      }
    }
  }
  return found
}

/** A page pushed in an app's main stack that leaves the system's black round the keyboard. */
function barePages(code) {
  return [
    ...code.matchAll(
      /\bnavigationDestination\(for: (?:NoteSummary|FileRoute|SettingsRoute|SettingsPage|[\w.]+\.Place)\.self\) \{/g,
    ),
  ]
    .filter((match) => {
      const open = match.index + match[0].length - 1
      return !/\.pageSurface\(\)/.test(code.slice(open, closing(code, open)))
    })
    .map((match) => match.index)
}

/** What each rule finds, the files it leaves alone, and what to do instead. */
export const RULES = {
  'silent-write': {
    find: matches(
      /\btry\? [^\n]*(?:\.write\(|\bmoveItem\(|\breplaceItem\w*\(|\bcreateFile\(|\.(?:edit|change|changeFile|add|put|save)\((?:text|data|path|note|at:)[^\n]*)/g,
    ),
    homes: [],
    instead: 'A write that fails must be seen: use `try` and say so, or log why it can be lost.',
  },
  'greenwich-day': {
    find: matches(
      /\.iso8601(?:\s*\.\w+\([^)\n]*\))*?\s*\.(?:year|month|day)\((?![^\n]*\.time)|\bISO8601DateFormatter\b[^\n]+prefix\(10\)|\[\.withFullDate\]|= \.withFullDate\b/g,
    ),
    homes: ['CivilDay.swift'],
    instead:
      'A day in a note is the day where the person is: write it with `CivilDay(date).stored`, read it with `CivilDay(stored:)`. The day of ISO 8601 is the one in Greenwich.',
  },
  'textkit-1': {
    find: matches(/\blayoutManager\b|\bNSLayoutManager\b/g),
    homes: [],
    instead:
      'Touching `layoutManager` turns a text view back to TextKit 1. Use `textLayoutManager`.',
  },
  'main-screen': {
    find: matches(/\b(?:NS|UI)Screen\.main\b/g),
    homes: [],
    instead: "The main screen is the key window's. Ask the view's own window, or `displayScale`.",
  },
  'twin-keys': {
    find: matches(/\buniqueKeysWithValues\b/g),
    homes: [],
    instead: 'Two equal keys close the app: use `Dictionary(_:uniquingKeysWith:)`.',
  },
  'late-answer': {
    find: lateAnswers,
    homes: [],
    instead:
      'A run that a newer one replaced still gets its answer: `guard !Task.isCancelled else { return }` between the `await` and the state it sets.',
  },
  'task-tuple': {
    find: taskTuples,
    homes: [],
    instead:
      'Optimised Swift 6.4 mixes up two `return (index, …)` of one `addTask`: work the answer out in a function and return one tuple.',
  },
  'skipped-default': {
    find: zeroedValues,
    homes: [],
    instead:
      "`init(usingTextLayoutManager:)` leaves a text view's stored values zeroed, and an optional number, range, tuple or enum is then not nil: use an optional or `lazy` class or list, or an enum whose first case is `none`.",
  },
  'storeless-preview': {
    find: storelessPreviews,
    homes: [],
    instead:
      'A preview is hosted outside the page and a view in it that reads the vault crashes: pass `.environment(store)`.',
  },
  'calls-itself': {
    find: matches(
      /\bfunc (\w+)\([^\n)]*\)(?: -> \w+)? \{\s*(?:guard [^\n]*\n\s*)*(?:return )?(?:[A-Z]\w*\.)?\1\(\)\s*\}/g,
    ),
    homes: [],
    instead: 'This function only calls itself, for ever.',
  },
  'bare-list': {
    find: bareLists,
    homes: [],
    instead: "A list stands on the system's grey without `.koreList()`.",
  },
  'lost-undo': {
    find: lostUndos,
    homes: ['EditorUndo.swift'],
    instead:
      'Undo knows nothing of this write and undoes the typing around it: use `view.edit(range, text)` on the iPhone, `shouldChangeText` first on the Mac.',
  },
  'stale-text': {
    find: staleTexts,
    homes: [],
    instead:
      'The note can change before this closure runs: read `textStorage.string` again inside it.',
  },
  'narrow-rows': {
    find: matches(/\brows\([^\n]*\bwidth: bounds\.width\b/g),
    homes: [],
    instead:
      'The bounds can be a hair narrower than the row that filled them, and its last item wraps with no room kept: place the rows measured with `proposal.width`.',
  },
  'bare-page': {
    find: barePages,
    homes: [],
    instead:
      "UIKit paints a pushed page in the system's background, black beside the keyboard: add `.pageSurface()`.",
  },
  'cut-lines': {
    find: matches(/\bbytes\.lines\b|\bawait \w+ in [\w.]+\.lines\b/g),
    homes: [],
    instead:
      "Foundation's `lines` also cuts at U+2028, inside a JSON string: read `.wireLines` (Chat/WireLines.swift).",
  },
  'page-wide-selection': {
    find: matches(/^[ \t]*@State (?:private )?var \w+ = BlockSelectionModel\.shared\b/gm),
    homes: ['BlockActionBar.swift', 'BlockHoldMenu.swift', 'NoteBarTitle.swift', 'FocusMode.swift'],
    instead:
      'A whole page that reads the selection is drawn again for every block selected: read it in the small view that shows it, as `WhileSelecting` does.',
  },
  'moving-transition': {
    find: matches(
      /\.transition\((?!\s*[^\n]*(?:ReduceMotion\.isOn|reduceMotion))\s*[^\n]*(?:\.move\(edge|\.offset\(|\.push\(|\.slide\b)/g,
    ),
    homes: [],
    instead:
      'With Reduce Motion on nothing slides: `.transition(ReduceMotion.isOn ? .opacity : …)`, on the Mac `MacTokens.reduceMotion`.',
  },
  'eager-share': {
    find: matches(/\bShareLink\(item: \w+(?:\.\w+)+\(/g),
    homes: [],
    instead:
      'The item is worked out each time the menu is drawn: give a `Transferable` that reads it when it is shared, as `NoteWords` does.',
  },
  'tab-environment': {
    find: matches(/\.environment\(\\\.\w+, tabs?(?:\.tab)? [=!]=/g),
    homes: [],
    instead:
      'A value of the environment that changes with the tab runs every page again: pass the `TabFront` of the tab, which tells only who asks.',
  },
  'unmeasured-column': {
    find: matches(/\bColumnHost\(rootView: (?!ColumnFrame\()/g),
    homes: [],
    instead:
      'Lines that wrap are measured as one long line: give the view its width with `ColumnFrame(column: session.columnWidth, content: …)`.',
  },
  'side-column': {
    find: matches(
      /\.frame\((?:minWidth: [^,\n]+, )?maxWidth: (?!\.infinity)[^\n]*(?:\n\s*(?:\.[^\n]*)?)*?\n\s*\.frame\((?:minWidth: 0, )?maxWidth: \.infinity, (?:maxHeight: \.infinity, )?alignment: \.(?:leading|topLeading)\)/g,
    ),
    // A PDF's card stands where its line starts, as every block of a note.
    homes: ['MacPDFCard.swift'],
    instead:
      'A page that stops at a width stands in the middle, not on the left with the rest empty: `.pageColumn(width)`, or `ColumnPage` when its title stays put (Containers.swift on the Mac).',
  },
  'nameless-icon': {
    find: namelessIcons,
    homes: [],
    instead: 'VoiceOver and the flows find a button by its name: add `.accessibilityLabel`.',
  },
  'saved-secret': {
    find: savedSecrets,
    // The Mac's fields: the sheet was only seen on the iPhone.
    homes: ['SettingsControls.swift'],
    instead:
      'iOS asks "Save Password?" over the page that opens after a hidden field: add `.secretField()`.',
  },
}

/** `source` with its comments blanked, every line and index in place. */
function withoutComments(source) {
  const blank = (text) => text.replaceAll(/[^\n]/g, ' ')
  return source
    .replaceAll(/\/\*[\s\S]*?\*\//g, blank)
    .replaceAll(
      /(^|[\s;{}])\/\/[^\n]*/g,
      (comment, lead) => lead + blank(comment.slice(lead.length)),
    )
}

/** Every broken rule in a file, as `{ rule, line }`; `classes` are the app's own. */
export function brokenRules(file, source, classes = new Set()) {
  const code = withoutComments(source)
  return Object.entries(RULES).flatMap(([rule, { find, homes }]) =>
    homes.includes(basename(file))
      ? []
      : find(code, classes).map((index) => ({
          rule,
          line: code.slice(0, index).split('\n').length,
        })),
  )
}

function total(counts) {
  return Object.values(counts)
    .flatMap((files) => Object.values(files))
    .reduce((sum, count) => sum + count, 0)
}

/** The spots over what the baseline allows, whether it allows more than there is, and the baseline after this run. */
export function compare(found, baseline) {
  const over = []
  const left = {}
  for (const [rule, files] of Object.entries(found)) {
    for (const [file, lines] of Object.entries(files)) {
      const allowed = baseline[rule]?.[file] ?? 0
      if (lines.length > allowed) over.push({ rule, file, lines, allowed })
      const kept = Math.min(lines.length, allowed)
      if (kept > 0) (left[rule] ??= {})[file] = kept
    }
  }
  return { over, left, stale: total(left) < total(baseline) }
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const files = execFileSync('git', ['ls-files', '--', ...APPS], { encoding: 'utf8' })
    .split('\n')
    .filter((file) => file.endsWith('.swift'))
  const sources = new Map(files.map((file) => [file, readFileSync(file, 'utf8')]))
  const classes = classNames([...sources.values()])
  const found = {}
  for (const [file, source] of sources) {
    for (const { rule, line } of brokenRules(file, source, classes)) {
      ;((found[rule] ??= {})[file] ??= []).push(line)
    }
  }
  const baseline = JSON.parse(readFileSync(BASELINE, 'utf8'))
  const { over, left, stale } = compare(found, baseline)
  const update = process.argv.includes('--update')
  if (update) {
    writeFileSync(BASELINE, `${JSON.stringify(left, null, 2)}\n`)
  }
  for (const { rule, file, lines, allowed } of over) {
    console.error(
      `${rule}: ${lines.map((line) => `${file}:${line}`).join(', ')} (allowed here: ${allowed})\n  ${RULES[rule].instead}`,
    )
  }
  if (stale && !update) {
    console.error(
      'Some of these are mended: run `node scripts/check-native-rules.mjs --update` and commit the baseline.',
    )
  }
  if (over.length > 0 || (stale && !update)) process.exit(1)
  console.log(`check-native-rules: ${files.length} files keep ${Object.keys(RULES).length} rules.`)
}
