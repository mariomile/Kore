// Finds the motion of a Native app that cannot hold 120 Hz by design: it
// animates a blur, a shadow, or a size that lays out what is inside again.
//
//   node scripts/native-motion.mjs apps/ios-native/KoreNative
//       fails on a new one, or on an allowance larger than what it covers
//   node scripts/native-motion.mjs apps/ios-native/KoreNative --list
//       prints every animation of the app, by file
//
// Move position, scale or opacity instead. What was there before the check,
// and what only looks like motion, has an allowance with its reason in the
// app's scripts/motion-allowances.json. That list only shrinks.
//
// It reads the text and knows the usual spellings. A size or a shadow held in
// a plain variable passes here: the flow tests (MotionCheck.swift) judge that.

import { readdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { parseArgs } from 'node:util'

const ANIMATION =
  /\bwithAnimation\b|\.animation\(|\.transition\(|\.matchedGeometryEffect\(|\bUIView\.(?:animate|transition)\b|\bUIViewPropertyAnimator\b|\bNSAnimationContext\.runAnimationGroup\b|\bCA(?:Basic|Spring|Keyframe)Animation\(|\.contentTransition\(|\.phaseAnimator\(|\.keyframeAnimator\(|\.symbolEffect\(|\.navigationTransition\(|\btoneFade\(|\bTimelineView\(/g

/** A value that changes: a choice between two, or one scaled by progress. */
const CHANGING = /\s\?\s|(?:progress|phase|eased|shown|lift)\b/

/**
 * A size chosen by something that can change while the view is up. Whether a
 * row has a second line (`detail == nil`), or fills its width, is not.
 */
const CHANGING_SIZE =
  /\b(?:width|height|maxWidth|maxHeight):(?![^,?]*[=!]= nil)(?![^,]*\? \.infinity : nil)(?:[^,]*\s\?\s|[^,]*\b(?:progress|phase|eased|shown|lift)\b)/

/** Blanks comments and long strings, keeping every line where it was. */
export function code(source) {
  return source.replace(
    /"""[\s\S]*?"""|"(?:\\.|[^"\\\n])*"|\/\/[^\n]*|\/\*[\s\S]*?\*\//g,
    (text) =>
      text.startsWith('"') && !text.startsWith('"""') ? text : text.replace(/[^\n]/g, ' '),
  )
}

/** The text from `start`, an opening bracket, to the one that closes it. */
function bracketed(text, start) {
  const pairs = { '(': ')', '{': '}' }
  const close = pairs[text[start]]
  let depth = 0
  for (let at = start; at < text.length; at++) {
    if (text[at] === text[start]) depth++
    else if (text[at] === close && --depth === 0) return text.slice(start, at + 1)
  }
  return text.slice(start)
}

function calls(text, pattern) {
  return [...text.matchAll(pattern)].map((match) => ({
    at: match.index,
    body: bracketed(text, match.index + match[0].length - 1),
  }))
}

/** What UIKit and AppKit animate: a call's arguments and its trailing closures. */
function animatedClosures(text) {
  return [
    ...text.matchAll(
      /\bUIView\.(?:animate|animateKeyframes|transition)(?=\()|\bUIViewPropertyAnimator(?=\()|\bNSAnimationContext\.runAnimationGroup\b/g,
    ),
  ].map((match) => {
    let end = match.index + match[0].length
    let body = ''
    for (let next; (next = /^\s*(?:\w+:\s*)?(?=[({])/.exec(text.slice(end)));) {
      const part = bracketed(text, end + next[0].length)
      body += part
      end += next[0].length + part.length
    }
    return { at: match.index, body }
  })
}

const RULES = {
  blur: (text) => [
    ...calls(text, /\.blur\(/g),
    ...[...text.matchAll(/\.blurReplace\b/g)].map(({ index }) => ({ at: index })),
  ],
  shadow: (text) => [
    ...calls(text, /\.shadow\(/g).filter(({ body }) => CHANGING.test(body)),
    ...calls(text, /\bCA(?:Basic|Spring|Keyframe)Animation\(/g).filter(({ body }) =>
      body.includes('"shadow'),
    ),
    ...animatedClosures(text).filter(({ body }) =>
      /\.shadow(?:Opacity|Radius|Offset|Path)\s*=/.test(body),
    ),
  ],
  size: (text) => [
    ...calls(text, /\.frame\(/g).filter(({ body }) => CHANGING_SIZE.test(body)),
    ...calls(text, /\bCA(?:Basic|Spring|Keyframe)Animation\(/g).filter(({ body }) =>
      /"bounds/.test(body),
    ),
    ...animatedClosures(text).filter(({ body }) =>
      /\blayoutIfNeeded\(\)|\blayoutSubtreeIfNeeded\(\)|\.constant\s*=/.test(body),
    ),
  ],
}

/** The costly motions of one Swift source: `{ rule, line }`, in order. */
export function costly(source) {
  const text = code(source)
  return Object.entries(RULES)
    .flatMap(([rule, find]) =>
      find(text).map(({ at }) => ({ rule, line: text.slice(0, at).split('\n').length })),
    )
    .sort((left, right) => left.line - right.line)
}

/** Every animation of one Swift source: `{ line, text }`. */
export function animations(source) {
  const lines = source.split('\n')
  const text = code(source)
  const found = new Set(
    [...text.matchAll(ANIMATION)].map((match) => text.slice(0, match.index).split('\n').length),
  )
  return [...found].map((line) => ({ line, text: lines[line - 1].trim() }))
}

/**
 * What to say about the tree: one line for each costly motion past its
 * allowance, and for each allowance larger than what it covers.
 */
export function judge(found, allowances) {
  const counts = new Map()
  for (const { rule, file, line } of found) {
    const key = `${rule} ${file}`
    counts.set(key, [...(counts.get(key) ?? []), line])
  }
  const keys = new Set([...counts.keys(), ...Object.keys(allowances)])
  return [...keys].sort().flatMap((key) => {
    const lines = counts.get(key) ?? []
    const allowed = allowances[key]?.count ?? 0
    if (lines.length > allowed)
      return [
        `${key}: ${lines.length} at lines ${lines.join(', ')}, ${allowed} allowed. Move position, scale or opacity instead.`,
      ]
    if (lines.length < allowed)
      return [
        `${key}: ${lines.length} left, ${allowed} allowed. Lower the allowance to ${lines.length}.`,
      ]
    return []
  })
}

function sources(app) {
  return readdirSync(app, { recursive: true })
    .filter((name) => name.endsWith('.swift'))
    .sort()
    .map((file) => ({ file, source: readFileSync(join(app, file), 'utf8') }))
}

function main() {
  const { values, positionals } = parseArgs({
    allowPositionals: true,
    options: { list: { type: 'boolean' } },
  })
  const [app] = positionals
  if (values.list) {
    for (const { file, source } of sources(app))
      for (const { line, text } of animations(source)) console.log(`${file}:${line}\t${text}`)
    return
  }
  const allowances = JSON.parse(
    readFileSync(join(app, '../scripts/motion-allowances.json'), 'utf8'),
  )
  const problems = judge(
    sources(app).flatMap(({ file, source }) =>
      costly(source).map((motion) => ({ ...motion, file })),
    ),
    allowances,
  )
  for (const problem of problems) console.error(`native-motion: ${problem}`)
  if (problems.length > 0) process.exit(1)
  console.log('native-motion: no new motion of a blur, a shadow or a size')
}

if (process.argv[1] === fileURLToPath(import.meta.url)) main()
