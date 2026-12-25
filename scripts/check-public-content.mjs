// The repo is public: fails when a change adds a capture, document or
// archive outside the app's own assets, an internal document, or a personal
// contact detail (the `detect changes` job in ci.yml).
//
//   git diff --unified=0 <base> <head> | node scripts/check-public-content.mjs
//
// Reads the diff on stdin, so a file already in the repo never fails a PR.

import { readFileSync } from 'node:fs'

const MEDIA =
  /\.(?:png|jpe?g|gif|webp|avif|hei[cf]|tiff?|bmp|pdf|mp4|m4v|mov|webm|mkv|m4a|mp3|wav|aac|caf|sqlite3?|db|zip|t?gz|tar|7z)$/i

// Where a picture ships with an app or a store page, plus `.pr-shots/`, the
// screenshots of a PR body (test vault only, see AGENTS.md).
const MEDIA_HOMES =
  /^(?:\.pr-shots\/\d+\/|apps\/desktop\/(?:src|public)\/|apps\/desktop\/src-tauri\/(?:icons|gen\/apple\/)|apps\/extension\/(?:public|store-assets)\/|apps\/ios-native\/(?:KoreNative\/Resources|KoreShare\/Assets\.xcassets)\/|apps\/macos-native\/(?:KoreMac\/Resources|WhatsNew)\/)/

// Plans, state, specs and audits live in the private Kore-internal repo. A PR
// from a clone made before the history was cleaned adds them back, and fails here.
const INTERNAL =
  /^(?:docs\/(?:plans|porting|superpowers|agents)\/|docs\/(?:STATE|roadmap|delivery-log|planning-index)\.md$|apps\/ios-native\/bench\/(?:spec|design|feedback|reference)\/|apps\/ios-native\/bench\/.*\.md$)/

const PERSONAL = [
  [
    'a personal email',
    /[\w.+-]+@(?:gmail|googlemail|icloud|hotmail|outlook|libero|virgilio|yahoo|proton|protonmail)\.[a-z]{2,3}\b/i,
  ],
  ['a phone number', /(?:\+|\b00)39[ .-]?3(?:[ .-]?\d){8,9}\b/],
]

/** What a git diff adds that must not be public, one line per finding. */
function privateContentIn(diff) {
  const findings = new Set()
  let file = ''
  let inHunk = false
  for (const line of diff.split('\n')) {
    // Both names are the same, except in a rename, which names its target.
    const header =
      /^diff --git "?a\/(.*?)"? "?b\/\1"?$/.exec(line) ?? /^rename to "?(.*?)"?$/.exec(line)
    if (line.startsWith('diff --git ')) inHunk = false
    if (line.startsWith('@@ ')) inHunk = true
    if (header && !inHunk) file = header[1]
    if (inHunk && line.startsWith('+')) {
      for (const [what, pattern] of PERSONAL) {
        if (pattern.test(line)) findings.add(`${file}: ${what}`)
      }
    } else if (line.startsWith('new file mode')) {
      if (INTERNAL.test(file)) findings.add(`${file}: an internal document`)
      if (MEDIA.test(file) && !MEDIA_HOMES.test(file)) {
        findings.add(`${file}: a capture, document or archive outside the app's assets`)
      }
    }
  }
  return [...findings]
}

const findings = privateContentIn(readFileSync(0, 'utf8'))
for (const finding of findings) console.error(`::error::${finding}`)
if (findings.length > 0) {
  console.error(
    'This repo is public. Captures from a real device or vault and internal documents never go in it (AGENTS.md).',
  )
  process.exit(1)
}
