#!/usr/bin/env node
// Turns "tokens only" (AGENTS.md, docs/design.md) into a check that fails.
//
// 1. Palette. A raw color (a hex, rgb()/hsl()/oklch()…, or a Tailwind palette
//    utility such as `bg-red-500` or `text-white`) may only be written in
//    `design-system/tokens/`. Everywhere else reads a token. The few places
//    that cannot — the exported HTML file that must render without the
//    app, the Obsidian canvas palette — are
//    listed in `colors-allowlist.json` with the reason and the exact count,
//    so a new color in those files fails too.
//
// 2. Contrast. Every text/background pair the tokens promise (docs/design.md)
//    is resolved through the real cascade of `colors.css` for every theme and
//    every preset accent, and checked against WCAG AA: 4.5:1 for text, 3:1
//    for muted meta text and non-text UI (the focus ring).
//
//   node scripts/check-colors.mjs
import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import ts from 'typescript'

const root = execFileSync('git', ['rev-parse', '--show-toplevel'], { encoding: 'utf8' }).trim()
const read = (file) => readFileSync(join(root, file), 'utf8')
const problems = []

// ---------------------------------------------------------------------------
// 1. Palette
// ---------------------------------------------------------------------------

const SOURCE = /^(?:apps|packages)\/.*\.(?:css|html|tsx?|jsx?|mjs)$/
// The SwiftUI apps take their tokens as generated Swift; the web files in their
// folders are vendored libraries and mock pages.
const NOT_SOURCE =
  /^apps\/(?:ios|macos)-native\/|\.test\.|\.spec\.|\.gen\.|\/src-tauri\/|\/test\/|\/tests\/|\/__fixtures__\/|\/fixtures\/|\.d\.ts$/

const HEX = /(?<![\w&#/-])#(?:[0-9a-f]{3,4}|[0-9a-f]{6}|[0-9a-f]{8})(?![\w-])/gi
// A color function with literal channels. Relative colors built from a token
// (`oklch(from var(--primary) …)`, Tailwind's `from_var(`) are derived, not raw.
const COLOR_FN =
  /(?<![a-zA-Z0-9-])(?:rgba?|hsla?|hwb|lab|lch|oklab|oklch)\((?![\s_]*from[\s_]+var\()/g
const PALETTE =
  'slate|gray|zinc|neutral|stone|red|orange|amber|yellow|lime|green|emerald|teal|cyan|sky|blue|indigo|violet|purple|fuchsia|pink|rose'
const UTILITY =
  'bg|text|border(?:-[trblxyse])?|ring|ring-offset|fill|stroke|from|via|to|outline|decoration|shadow|divide|accent|caret|placeholder'
const TAILWIND = new RegExp(
  String.raw`(?<![\w-])(?:${UTILITY})-(?:(?:${PALETTE})-\d{2,3}|white|black)(?![\w-])`,
  'g',
)

/**
 * The parts of a file a color can hide in. CSS and HTML: everything but
 * comments. Scripts: string literals only, so `#private` fields, `#123`
 * issue refs in comments and markdown `#tags` built in code stay out.
 */
function colorBearingText(file, text) {
  if (/\.(?:css|html)$/.test(file)) {
    return text.replaceAll(/\/\*[\s\S]*?\*\//g, ' ').replaceAll(/<!--[\s\S]*?-->/g, ' ')
  }
  const source = ts.createSourceFile(file, text, ts.ScriptTarget.Latest, false, scriptKind(file))
  const strings = []
  const visit = (node) => {
    if (
      ts.isStringLiteral(node) ||
      ts.isNoSubstitutionTemplateLiteral(node) ||
      ts.isTemplateHead(node) ||
      ts.isTemplateMiddle(node) ||
      ts.isTemplateTail(node)
    ) {
      strings.push(node.text)
    }
    ts.forEachChild(node, visit)
  }
  visit(source)
  return strings.join('\n')
}

function scriptKind(file) {
  if (file.endsWith('.tsx')) return ts.ScriptKind.TSX
  if (file.endsWith('.jsx')) return ts.ScriptKind.JSX
  return /\.m?js$/.test(file) ? ts.ScriptKind.JS : ts.ScriptKind.TS
}

function rawColors(file) {
  const text = colorBearingText(file, read(file))
  return [
    ...(text.match(HEX) ?? []),
    ...(text.match(COLOR_FN) ?? []),
    ...(text.match(TAILWIND) ?? []),
  ]
}

const allowlist = JSON.parse(read('scripts/colors-allowlist.json'))
const files = execFileSync('git', ['ls-files', '--', 'apps', 'packages'], {
  cwd: root,
  encoding: 'utf8',
})
  .split('\n')
  .filter((file) => SOURCE.test(file) && !NOT_SOURCE.test(file))

const seen = new Set()
for (const file of files) {
  const found = rawColors(file)
  const entry = allowlist[file]
  if (entry) seen.add(file)
  const allowed = entry?.count ?? 0
  if (found.length > allowed) {
    const sample = [...new Set(found)].slice(0, 6).join(', ')
    problems.push(
      entry
        ? `${file}: ${found.length} raw colors, allowlisted ${allowed} (${sample}). Use a token from design-system/tokens/.`
        : `${file}: raw color ${sample}. Use a token from design-system/tokens/ (or allowlist it with a reason).`,
    )
  } else if (found.length < allowed) {
    problems.push(
      `${file}: ${found.length} raw colors now; lower its allowlist count from ${allowed}.`,
    )
  }
}
for (const [file, entry] of Object.entries(allowlist)) {
  if (!seen.has(file)) problems.push(`colors-allowlist.json: ${file} no longer exists; remove it.`)
  if (!entry.reason?.trim()) problems.push(`colors-allowlist.json: ${file} needs a reason.`)
}

// ---------------------------------------------------------------------------
// 2. Contrast
// ---------------------------------------------------------------------------

const COLORS = read('design-system/tokens/colors.css')
function scoped(attr) {
  return [
    ...new Set(
      [...COLORS.matchAll(new RegExp(String.raw`\[${attr}='([a-z-]+)'\]`, 'g'))].map((m) => m[1]),
    ),
  ]
}
// The theme family lives in the settings schema (DARK_THEME_IDS), which
// theme-tokens.test.ts keeps in step with the scopes here.
const darkIds = /DARK_THEME_IDS[^=]*=\s*\[([^\]]*)\]/.exec(
  read('packages/core/src/settings/schema-appearance.ts'),
)?.[1]
if (!darkIds) throw new Error('DARK_THEME_IDS not found in schema-appearance.ts')
const DARK_THEMES = [...darkIds.matchAll(/'([a-z-]+)'/g)].map((m) => m[1])
const THEMES = [...new Set(['light', 'dark', ...scoped('data-theme')])]
// `indigo` is the base ramp and has no scope of its own.
const ACCENTS = [...new Set(['indigo', ...scoped('data-accent')])]

const GROUNDS = ['surface', 'surface-app']

/**
 * What docs/design.md promises, as `{ fg, on, floor, every }`. A background
 * with alpha (a wash, a selected row) is composited over both grounds and a
 * translucent ink over its background, so washes and Space's alpha inks are
 * judged as painted. `every` pairs are tuned per accent (the label on a
 * fill, the soft chip), so every preset accent must hold them; the others
 * hold for each theme's stock accent, since a pale accent the user picks
 * trades some contrast away by choice (docs/design.md, Focus).
 */
const PAIRS = [
  { fg: 'text', on: [...GROUNDS, 'surface-active'], floor: 4.5 },
  // A selected row switches its label to `--text` (docs/design.md, States).
  { fg: 'text-secondary', on: GROUNDS, floor: 4.5 },
  { fg: 'text-muted', on: GROUNDS, floor: 3 },
  { fg: 'danger', on: [...GROUNDS, 'danger-soft'], floor: 4.5 },
  { fg: 'warning', on: [...GROUNDS, 'warning-soft'], floor: 4.5 },
  { fg: 'success', on: [...GROUNDS, 'success-soft'], floor: 4.5 },
  { fg: 'text-on-inverse', on: ['surface-inverse'], floor: 4.5 },
  { fg: 'accent', on: GROUNDS, floor: 4.5 },
  { fg: 'focus-ring', on: GROUNDS, floor: 3 },
  { fg: 'text-on-brand', on: ['accent-fill', 'accent-fill-hover'], floor: 4.5, every: true },
  { fg: 'accent-soft-text', on: ['accent-soft'], floor: 4.5, every: true },
]

/** Top-level rules of a stylesheet, in source order: `{ selectors, declarations }`. */
function parseRules(css) {
  const rules = []
  const body = css.replaceAll(/\/\*[\s\S]*?\*\//g, '')
  for (const [, selectorText, block] of body.matchAll(/([^{}]+)\{([^{}]*)\}/g)) {
    const declarations = new Map()
    for (const [, name, value] of block.matchAll(/(--[\w-]+)\s*:\s*([^;]+);/g)) {
      declarations.set(name, value.trim())
    }
    const selectors = selectorText.split(',').map((s) => s.trim())
    rules.push({ selectors, declarations })
  }
  return rules
}

const SIMPLE = /:not\([^)]*\)|:root|\.[\w-]+|\[[^\]]+\]/g

/**
 * Whether a selector matches the document root, and how specific it is. Only
 * the shapes the token files use: `:root`, `.class`, `[attr]`, `[attr='v']`
 * and `:not(…)` of those, compounded. Anything else (`.kore-space`, a
 * descendant) is not the root and does not match.
 */
function matchRoot(selector, element) {
  const parts = selector.match(SIMPLE) ?? []
  if (parts.join('') !== selector.replaceAll(/\s+/g, '')) return { matches: false, specificity: 0 }
  let matches = true
  let specificity = 0
  for (const part of parts) {
    if (part.startsWith(':not(')) {
      const inner = matchRoot(part.slice(5, -1), element)
      matches &&= !inner.matches
      specificity += inner.specificity
    } else if (part.startsWith('.')) {
      matches &&= element.classes.has(part.slice(1))
      specificity += 1
    } else if (part.startsWith('[')) {
      const [, name, value] = /^\[([\w-]+)(?:='([^']*)')?\]$/.exec(part) ?? []
      matches &&= name in element.attrs && (value === undefined || element.attrs[name] === value)
      specificity += 1
    } else {
      specificity += 1
    }
  }
  return { matches, specificity }
}

const RULES = parseRules(COLORS)

/** Every custom property on the root for one theme and accent, cascaded. */
function cascade(theme, accent) {
  const dark = DARK_THEMES.includes(theme)
  const element = {
    classes: new Set(dark ? ['dark'] : []),
    attrs: { 'data-theme': theme, 'data-accent': accent },
  }
  const winners = new Map()
  for (const rule of RULES) {
    const matched = rule.selectors.map((s) => matchRoot(s, element)).filter((m) => m.matches)
    if (matched.length === 0) continue
    const specificity = Math.max(...matched.map((m) => m.specificity))
    for (const [name, value] of rule.declarations) {
      const current = winners.get(name)
      if (!current || specificity >= current.specificity) {
        winners.set(name, { value, specificity })
      }
    }
  }
  return new Map([...winners].map(([name, { value }]) => [name, value]))
}

/** `[r, g, b, a]` with channels 0..255 and alpha 0..1. */
function parseColor(input, props, depth = 0) {
  const value = input.trim()
  if (depth > 20) throw new Error(`var() cycle at ${value}`)
  const variable = /^var\(\s*(--[\w-]+)\s*(?:,\s*(.+))?\)$/.exec(value)
  if (variable) {
    const resolved = props.get(variable[1]) ?? variable[2]
    if (resolved === undefined) throw new Error(`${variable[1]} is not defined`)
    return parseColor(resolved, props, depth + 1)
  }
  if (value === 'transparent') return [0, 0, 0, 0]
  const hex = /^#([0-9a-f]{3,8})$/i.exec(value)?.[1]
  if (hex) {
    const full = hex.length <= 4 ? [...hex].map((c) => c + c).join('') : hex
    const n = (i) => Number.parseInt(full.slice(i, i + 2), 16)
    return [n(0), n(2), n(4), full.length === 8 ? n(6) / 255 : 1]
  }
  const fn = /^(rgba?|hsla?)\((.*)\)$/i.exec(value)
  if (fn) {
    const nums = fn[2].split(/[\s,/]+/).filter(Boolean)
    const alpha = nums[3] === undefined ? 1 : channel(nums[3], 1)
    if (fn[1].startsWith('rgb')) return [...nums.slice(0, 3).map((c) => channel(c, 255)), alpha]
    return [
      ...hslToRgb(Number.parseFloat(nums[0]), channel(nums[1], 1), channel(nums[2], 1)),
      alpha,
    ]
  }
  const mix = /^color-mix\(\s*in srgb\s*,(.*)\)$/i.exec(value)
  if (mix) {
    const [a, b] = splitTopLevel(mix[1]).map((part) => {
      const weighted = /^(.*?)\s+([\d.]+)%$/.exec(part.trim())
      return weighted
        ? { color: parseColor(weighted[1], props, depth + 1), weight: Number(weighted[2]) / 100 }
        : { color: parseColor(part, props, depth + 1), weight: undefined }
    })
    const wa = a.weight ?? 1 - (b.weight ?? 0.5)
    const wb = b.weight ?? 1 - wa
    // CSS Color 5: premultiplied interpolation, then un-premultiply.
    const alpha = a.color[3] * wa + b.color[3] * wb
    const rgb = [0, 1, 2].map((i) =>
      alpha === 0 ? 0 : (a.color[i] * a.color[3] * wa + b.color[i] * b.color[3] * wb) / alpha,
    )
    return [...rgb, alpha]
  }
  throw new Error(`cannot read color ${value}`)
}

function channel(text, scale) {
  return text.endsWith('%') ? (Number.parseFloat(text) / 100) * scale : Number.parseFloat(text)
}

function hslToRgb(h, s, l) {
  const k = (n) => (n + h / 30) % 12
  const a = s * Math.min(l, 1 - l)
  const f = (n) => l - a * Math.max(-1, Math.min(k(n) - 3, 9 - k(n), 1))
  return [f(0) * 255, f(8) * 255, f(4) * 255]
}

function splitTopLevel(text) {
  const parts = []
  let depth = 0
  let start = 0
  for (let i = 0; i < text.length; i++) {
    if (text[i] === '(') depth++
    else if (text[i] === ')') depth--
    else if (text[i] === ',' && depth === 0) {
      parts.push(text.slice(start, i))
      start = i + 1
    }
  }
  parts.push(text.slice(start))
  return parts
}

const WHITE = [255, 255, 255, 1]

/** `top` painted over an opaque `bottom`. */
function over(top, bottom) {
  const a = top[3]
  return [...[0, 1, 2].map((i) => top[i] * a + bottom[i] * (1 - a)), 1]
}

function luminance([r, g, b]) {
  const linear = (c) => {
    const s = c / 255
    return s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4
  }
  return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
}

function contrast(a, b) {
  const [hi, lo] = [luminance(a), luminance(b)].sort((x, y) => y - x)
  return (hi + 0.05) / (lo + 0.05)
}

let checks = 0
for (const theme of THEMES) {
  for (const accent of ACCENTS) {
    const props = cascade(theme, accent)
    const color = (token) => parseColor(`var(--${token})`, props)
    const page = over(color('surface-app'), WHITE)
    const card = over(color('surface'), page)
    for (const { fg, on, floor, every } of PAIRS) {
      if (accent !== 'indigo' && !every) continue
      for (const bg of on) {
        const grounds = bg === 'surface-app' ? [page] : bg === 'surface' ? [card] : [card, page]
        const ratio = Math.min(
          ...grounds.map((ground) => {
            const back = over(color(bg), ground)
            return contrast(over(color(fg), back), back)
          }),
        )
        checks++
        if (ratio < floor) {
          const who = every ? `${theme}/${accent}` : theme
          problems.push(
            `contrast ${who}: --${fg} on --${bg} is ${ratio.toFixed(2)}:1, needs ${floor}:1.`,
          )
        }
      }
    }
  }
}

if (problems.length > 0) {
  console.error('Off-palette colors or contrast below WCAG AA (see AGENTS.md, Design system):')
  for (const problem of problems) console.error(`  ${problem}`)
  process.exit(1)
}
console.log(
  `colors: ${files.length} files on the palette, ${checks} contrast pairs at WCAG AA across ${THEMES.length} themes and ${ACCENTS.length} accents`,
)
