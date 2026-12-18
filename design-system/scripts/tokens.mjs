// Reads design-system/tokens/*.css into one plain model that every generator
// prints from: the Elyx library (gen-elyx.mjs) and Kore Native's Swift tokens
// (apps/ios-native/scripts/gen-tokens.mjs). The CSS stays the single source;
// the tables below (type roles, rows) are the Native design system's
// (specs/kore-native-design-system.md sections 2 and 3), kept here so every
// output carries the same numbers.
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const tokensDir = join(dirname(fileURLToPath(import.meta.url)), '../tokens')
const css = (name) => readFileSync(join(tokensDir, name), 'utf8')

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
  const hits = []
  sources.flatMap(rules).forEach((rule, order) => {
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

// ---- Colours: every value becomes sRGB 0...1 with alpha ----

function hsl(h, s, l) {
  s /= 100
  l /= 100
  const k = (n) => (n + h / 30) % 12
  const a = s * Math.min(l, 1 - l)
  const f = (n) => l - a * Math.max(-1, Math.min(k(n) - 3, Math.min(9 - k(n), 1)))
  return [f(0), f(8), f(4)]
}

export function color(value) {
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

export const themes = [
  'light',
  'ash',
  'paper',
  'dark',
  'graphite',
  'ink',
  'space',
  'midnight',
  'codex',
]
export const darkThemes = new Set(['dark', 'graphite', 'ink', 'space', 'midnight', 'codex'])
export const accents = [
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
export const defaultAccent = 'indigo'
export const colorTokens = [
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

/** Every semantic colour of colors.css for one theme and accent: token → [r, g, b, a]. */
export function palette(theme, accent = defaultAccent) {
  const root = {
    classes: darkThemes.has(theme) ? ['dark'] : [],
    attrs: {
      'data-accent': accent,
      ...(theme === 'light' || theme === 'dark' ? {} : { 'data-theme': theme }),
    },
  }
  const vars = computed([css('colors.css')], root)
  return Object.fromEntries(colorTokens.map((t) => [t, color(resolve(vars, vars[`--${t}`]))]))
}

// ---- Spacing, radius, motion ----

const px = (v) => {
  const s = v.trim()
  if (s === '0') return 0
  if (s.endsWith('rem')) return parseFloat(s) * 16
  if (s.endsWith('px')) return parseFloat(s)
  throw new Error(`cannot read length ${s}`)
}
const spaceVars = computed([css('spacing.css')], { classes: [], attrs: {} })

/** spacing.css `--space-N` as [N, points], ascending. */
export const spacing = Object.keys(spaceVars)
  .filter((k) => /^--space-\d+$/.test(k))
  .map((k) => [Number(k.slice(8)), px(spaceVars[k])])
  .sort((a, b) => a[0] - b[0])

/** `--radius` per Settings > Appearance > Corners (standard is the CSS default). */
export const corners = Object.fromEntries(
  Object.entries({ sharp: 'sharp', small: 'small', standard: undefined, round: 'round' }).map(
    ([name, attr]) => {
      const vars = computed([css('colors.css'), css('spacing.css')], {
        classes: [],
        attrs: attr ? { 'data-radius': attr } : {},
      })
      return [name, px(vars['--radius'])]
    },
  ),
)

/** The radius ramp spacing.css derives from one `--radius`. */
export const radiusRamp = (r) => ({
  sm: Math.max(0, r - 4),
  md: Math.max(0, r - 2),
  lg: r,
  xl: r + 4,
  xl2: r + 8,
})

const ms = (v) => parseFloat(v)
/** Three springs and a fade: seconds and damping. Nothing else moves. */
export const motion = {
  ...Object.fromEntries(
    ['snappy', 'smooth', 'bouncy'].map((name) => [
      name,
      {
        duration: ms(spaceVars[`--spring-${name}-duration`]) / 1000,
        damping: Number(spaceVars[`--spring-${name}-damping`]),
      },
    ]),
  ),
  fade: ms(spaceVars['--fade-duration']) / 1000,
}

// ---- Native design system tables (spec sections 2 and 3) ----

/** Type roles: [name, iPhone size, iPhone weight, Mac size, Mac weight, use]. */
export const roles = [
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

/** Row heights and alignment columns, in points, per platform. */
export const layout = {
  iphone: {
    rowSingle: 44,
    rowDouble: 56,
    rowNote: 64,
    margin: 16,
    cardInset: 4,
    cardPadding: 16,
    rowInset: 12,
    accessory: 16,
    glyph: 20,
    glyphSlot: 24,
    glyphGap: 12,
    hit: 44,
    iconButton: 36,
    control: 32,
    chip: 28,
    tag: 22,
    pageGutter: 16,
  },
  mac: {
    rowSingle: 28,
    rowDouble: 44,
    rowNote: 44,
    margin: 16,
    cardInset: 4,
    cardPadding: 12,
    rowInset: 8,
    accessory: 12,
    pageGutter: 32,
    glyph: 16,
    glyphSlot: 20,
    glyphGap: 8,
    hit: 28,
    iconButton: 28,
    control: 24,
    chip: 22,
    tag: 18,
  },
}
