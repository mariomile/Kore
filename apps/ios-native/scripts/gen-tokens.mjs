#!/usr/bin/env node
// Generates KoreNative/Design/KoreTokens.gen.swift from design-system/tokens/*.css.
// The Swift file is plain Swift (no UIKit, AppKit or SwiftUI) so the iPhone and
// the Mac apps both compile it. Run: node apps/ios-native/scripts/gen-tokens.mjs
// `--check` exits 1 when the committed file is stale (CI).
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
const repo = join(here, '../../..')
const out = join(here, '../KoreNative/Design/KoreTokens.gen.swift')
const css = (name) => readFileSync(join(repo, 'design-system/tokens', name), 'utf8')

// ---- A tiny cascade over the custom properties on the root element ----

function rules(source) {
  const text = source.replace(/\/\*[\s\S]*?\*\//g, '')
  const found = []
  const re = /([^{}]+)\{([^{}]*)\}/g
  let m
  while ((m = re.exec(text))) {
    const selectors = m[1]
      .split(',')
      .map((s) => s.trim())
      .filter(Boolean)
    const decls = {}
    for (const part of m[2].split(';')) {
      const i = part.indexOf(':')
      if (i < 0) continue
      const name = part.slice(0, i).trim()
      if (name.startsWith('--'))
        decls[name] = part
          .slice(i + 1)
          .trim()
          .replace(/\s+/g, ' ')
    }
    found.push({ selectors, decls })
  }
  return found
}

// Does `selector` match a root with these attributes? Returns its specificity or -1.
function match(selector, root) {
  let s = selector
  let spec = 0
  const take = (re, test) => {
    s = s.replace(re, (...g) => {
      if (!test(...g)) spec = -1e9
      else spec += 1
      return ''
    })
  }
  take(/:not\(\[([a-z-]+)='([^']*)'\]\)/g, (_, a, v) => root.attrs[a] !== v)
  take(/\[([a-z-]+)='([^']*)'\]/g, (_, a, v) => root.attrs[a] === v)
  take(/\[([a-z-]+)\]/g, (_, a) => root.attrs[a] !== undefined)
  take(/\.([a-z-]+)/g, (_, c) => root.classes.includes(c))
  take(/:root/g, () => true)
  return s.trim() === '' && spec > 0 ? spec : -1
}

function computed(sources, root) {
  const all = sources.flatMap(rules)
  const hits = []
  all.forEach((rule, order) => {
    for (const sel of rule.selectors) {
      const spec = match(sel, root)
      if (spec > 0) hits.push({ spec, order, decls: rule.decls })
    }
  })
  hits.sort((a, b) => a.spec - b.spec || a.order - b.order)
  const vars = {}
  for (const h of hits) Object.assign(vars, h.decls)
  return vars
}

function resolve(vars, value, depth = 0) {
  if (depth > 20) throw new Error(`var cycle in ${value}`)
  return value.replace(/var\((--[a-z0-9-]+)(?:,\s*([^)]+))?\)/g, (_, name, fallback) => {
    const v = vars[name] ?? fallback
    if (v === undefined) throw new Error(`unknown ${name}`)
    return resolve(vars, v, depth + 1)
  })
}

// ---- Colours ----

function hsl(h, s, l) {
  s /= 100
  l /= 100
  const k = (n) => (n + h / 30) % 12
  const a = s * Math.min(l, 1 - l)
  const f = (n) => l - a * Math.max(-1, Math.min(k(n) - 3, Math.min(9 - k(n), 1)))
  return [f(0), f(8), f(4)]
}

function color(value) {
  const v = value.trim()
  let m
  if (v === 'transparent') return [0, 0, 0, 0]
  if ((m = v.match(/^#([0-9a-f]{6})$/i))) {
    const n = parseInt(m[1], 16)
    return [((n >> 16) & 255) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255, 1]
  }
  if ((m = v.match(/^#([0-9a-f]{3})$/i))) {
    const [r, g, b] = m[1].split('').map((c) => parseInt(c + c, 16) / 255)
    return [r, g, b, 1]
  }
  if ((m = v.match(/^rgba?\(([^)]+)\)$/))) {
    const p = m[1]
      .split(/[\s,/]+/)
      .filter(Boolean)
      .map(Number)
    return [p[0] / 255, p[1] / 255, p[2] / 255, p[3] ?? 1]
  }
  if ((m = v.match(/^hsla?\(([^)]+)\)$/))) {
    const p = m[1]
      .split(/[\s,/]+/)
      .filter(Boolean)
      .map((x) => parseFloat(x))
    return [...hsl(p[0], p[1], p[2]), p[3] ?? 1]
  }
  if ((m = v.match(/^color-mix\(in srgb, (.+) (\d+(?:\.\d+)?)%, (.+)\)$/))) {
    const a = color(m[1])
    const b = color(m[3])
    const p = Number(m[2]) / 100
    // Premultiplied sRGB interpolation, as the browser does.
    const alpha = a[3] * p + b[3] * (1 - p)
    if (alpha === 0) return [0, 0, 0, 0]
    const ch = (i) => (a[i] * a[3] * p + b[i] * b[3] * (1 - p)) / alpha
    return [ch(0), ch(1), ch(2), alpha]
  }
  throw new Error(`cannot read colour ${v}`)
}

const themes = ['light', 'ash', 'paper', 'dark', 'graphite', 'ink', 'space', 'midnight', 'codex']
const darkThemes = new Set(['dark', 'graphite', 'ink', 'space', 'midnight', 'codex'])
const accents = [
  'indigo',
  'violet',
  'purple',
  'pink',
  'rose',
  'red',
  'orange',
  'amber',
  'lime',
  'green',
  'emerald',
  'teal',
  'cyan',
  'sky',
  'blue',
  'slate',
]
const colorTokens = [
  'surface',
  'surface-app',
  'surface-sunken',
  'surface-hover',
  'surface-active',
  'surface-inverse',
  'text',
  'text-secondary',
  'text-muted',
  'text-on-brand',
  'text-on-inverse',
  'border',
  'border-strong',
  'border-focus',
  'input-bg',
  'rule',
  'accent',
  'accent-hover',
  'accent-fill',
  'accent-fill-hover',
  'accent-soft',
  'accent-soft-text',
  'focus-ring',
  'danger',
  'warning',
  'success',
  'danger-soft',
  'warning-soft',
  'success-soft',
  'scrim',
  'on-scrim',
]
const camel = (s) => s.replace(/-([a-z0-9])/g, (_, c) => c.toUpperCase())
const num = (x) => {
  const r = Math.round(x * 10000) / 10000
  return Number.isInteger(r) ? `${r}` : `${r}`
}
const rgba = ([r, g, b, a]) => `.init(${num(r)}, ${num(g)}, ${num(b)}, ${num(a)})`

const colorSource = [css('colors.css')]
const palettes = []
for (const theme of themes) {
  for (const accent of accents) {
    const root = {
      classes: darkThemes.has(theme) ? ['dark'] : [],
      attrs: {
        'data-accent': accent,
        ...(theme === 'light' || theme === 'dark' ? {} : { 'data-theme': theme }),
      },
    }
    const vars = computed(colorSource, root)
    const values = colorTokens.map((t) => rgba(color(resolve(vars, vars[`--${t}`]))))
    palettes.push({ theme, accent, values })
  }
}

// ---- Spacing, radius, motion ----

const spaceVars = computed([css('spacing.css')], { classes: [], attrs: {} })
const px = (v) => {
  const s = v.trim()
  if (s === '0') return 0
  if (s.endsWith('rem')) return parseFloat(s) * 16
  if (s.endsWith('px')) return parseFloat(s)
  throw new Error(`cannot read length ${s}`)
}
const spacing = Object.keys(spaceVars)
  .filter((k) => /^--space-\d+$/.test(k))
  .map((k) => [Number(k.slice(8)), px(spaceVars[k])])
  .sort((a, b) => a[0] - b[0])
const corners = { sharp: 'sharp', small: 'small', standard: undefined, round: 'round' }
const radius = Object.entries(corners).map(([name, attr]) => {
  const vars = computed([css('colors.css'), css('spacing.css')], {
    classes: [],
    attrs: attr ? { 'data-radius': attr } : {},
  })
  return [name, px(vars['--radius'])]
})
const ms = (v) => parseFloat(v)
const bezier = (v) =>
  v
    .match(/cubic-bezier\(([^)]+)\)/)[1]
    .split(',')
    .map((x) => num(Number(x)))

// ---- Type roles (spec section 2): points, weight; iPhone and Mac ----

const roles = [
  ['title', 28, 'semibold', 28, 'semibold', 'Note subject, Daily date, chat greeting.'],
  ['headline', 17, 'semibold', 14, 'semibold', 'Header title, sheet title, Mac page header.'],
  ['body', 17, 'regular', 16, 'regular', 'Note prose.'],
  [
    'row',
    16,
    'regular',
    13,
    'regular',
    'Row title, menu item (a note title in a note list is medium).',
  ],
  [
    'control',
    15,
    'regular',
    13,
    'regular',
    'Buttons, pills, chips, segmented, row values (selected: medium).',
  ],
  ['secondary', 13, 'regular', 12, 'regular', 'Subtitles, previews, section labels.'],
  ['meta', 12, 'regular', 12, 'regular', 'Dates, counts, table headers.'],
]

// ---- Swift ----

const lines = []
const w = (s = '') => lines.push(s)
w('// Generated by apps/ios-native/scripts/gen-tokens.mjs from design-system/tokens/*.css')
w('// and the type roles of bench/spec/kore-native-design-system.md. Do not edit:')
w('// change the CSS (or the roles table in the script) and run the script again.')
w('// Plain Swift on purpose: the iPhone and the Mac apps both compile this file.')
w()
w('/// An sRGB colour with alpha, 0...1.')
w('struct KoreRGBA: Equatable, Sendable {')
w('    let red: Double, green: Double, blue: Double, alpha: Double')
w('    init(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double) {')
w('        self.red = red; self.green = green; self.blue = blue; self.alpha = alpha')
w('    }')
w('}')
w()
w('enum KoreTokensGen {')
w('    /// `data-theme` (light and dark are the bare families).')
w('    enum Theme: String, CaseIterable, Sendable {')
w(`        case ${themes.join(', ')}`)
w('        var isDark: Bool {')
w('        switch self {')
w(`        case ${[...darkThemes].map((t) => '.' + t).join(', ')}: true`)
w('        default: false')
w('        }')
w('        }')
w('    }')
w()
w('    /// `data-accent`.')
w('    enum Accent: String, CaseIterable, Sendable {')
w(`        case ${accents.join(', ')}`)
w('    }')
w()
w('    /// Every semantic colour of colors.css for one theme and accent.')
w('    struct Palette: Equatable, Sendable {')
for (const t of colorTokens) w(`        let ${camel(t)}: KoreRGBA`)
w('    }')
w()
w('    static func palette(_ theme: Theme, _ accent: Accent) -> Palette {')
w('        table[theme.rawValue + "/" + accent.rawValue]!')
w('    }')
w()
w('    private static let table: [String: Palette] = [')
for (const p of palettes) {
  w(`        "${p.theme}/${p.accent}": Palette(`)
  p.values.forEach((v, i) =>
    w(`            ${camel(colorTokens[i])}: ${v}${i < p.values.length - 1 ? ',' : ''}`),
  )
  w('        ),')
}
w('    ]')
w()
w('    /// spacing.css `--space-N`, in points.')
w('    enum Space {')
for (const [n, v] of spacing) w(`        static let s${n}: Double = ${num(v)}`)
w('    }')
w()
w('    /// `--radius` per Settings > Appearance > Corners; the ramp derives from it.')
w('    enum Corners: String, CaseIterable, Sendable {')
w('        case sharp, small, standard = "default", round')
w('        var radius: Double {')
w('            switch self {')
for (const [name, v] of radius) w(`            case .${name}: ${num(v)}`)
w('            }')
w('        }')
w('        var sm: Double { max(0, radius - 4) }')
w('        var md: Double { max(0, radius - 2) }')
w('        var lg: Double { radius }')
w('        var xl: Double { radius + 4 }')
w('        var xl2: Double { radius + 8 }')
w('    }')
w()
w('    /// spacing.css motion.')
w('    enum Motion {')
w(`        static let fast: Double = ${ms(spaceVars['--duration-fast']) / 1000}`)
w(`        static let base: Double = ${ms(spaceVars['--duration-base']) / 1000}`)
w(`        static let slow: Double = ${ms(spaceVars['--duration-slow']) / 1000}`)
w(
  `        static let easeStandard: (Double, Double, Double, Double) = (${bezier(spaceVars['--ease-standard']).join(', ')})`,
)
w(
  `        static let easeSwift: (Double, Double, Double, Double) = (${bezier(spaceVars['--ease-swift']).join(', ')})`,
)
w('    }')
w()
w('    enum Weight: Sendable { case regular, medium, semibold }')
w()
w('    /// The type roles (design system section 2). Pages use a role, never a size.')
w('    enum Role: String, CaseIterable, Sendable {')
w(`        case ${roles.map((r) => r[0]).join(', ')}`)
w('        var iPhone: (size: Double, weight: Weight) {')
w('            switch self {')
for (const r of roles) w(`            case .${r[0]}: (${r[1]}, .${r[2]})`)
w('            }')
w('        }')
w('        var mac: (size: Double, weight: Weight) {')
w('            switch self {')
for (const r of roles) w(`            case .${r[0]}: (${r[3]}, .${r[4]})`)
w('            }')
w('        }')
w('    }')
w('}')
const swift = lines.join('\n') + '\n'

if (process.argv.includes('--check')) {
  let current = ''
  try {
    current = readFileSync(out, 'utf8')
  } catch {}
  if (current !== swift) {
    console.error('KoreTokens.gen.swift is stale: run node apps/ios-native/scripts/gen-tokens.mjs')
    process.exit(1)
  }
} else {
  mkdirSync(dirname(out), { recursive: true })
  writeFileSync(out, swift)
  console.log(`wrote ${out} (${palettes.length} palettes)`)
}
