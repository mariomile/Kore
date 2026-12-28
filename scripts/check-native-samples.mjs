// Samples, seeds and comments of the Native apps are invented: they never name
// the owner, their vault or a private folder (AGENTS.md, "The repo is public").
//
//   node scripts/check-native-samples.mjs
import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'

const APPS = ['apps/ios-native', 'apps/macos-native', 'apps/native-core']

/** The repo's own address (`mariomile/Kore`) is no private name. */
const PRIVATE =
  /\bmario\b|\bmariomile\b(?!\/kore\b)|\bmiletta\b|\bmarioverse\b|\/mnt\/project-files\b/i

/** Demo text and an address the apps ship today: how many lines hold each. */
const SHIPPED = {
  'apps/ios-native/KoreNative/Chat/DemoEngine.swift': 1,
  'apps/ios-native/KoreNative/Sync/GitHubAPI.swift': 1,
  'apps/ios-native/KoreNative/UI/CloudVersionsScreens.swift': 2,
  'apps/macos-native/KoreMac/UI/CloudVersionsUI.swift': 2,
}

/** The lines of `file` that name something private, as `file:line`, unless it ships that many. */
export function privateLines(file, text) {
  const found = text
    .split('\n')
    .flatMap((line, index) => (PRIVATE.test(line) ? [`${file}:${index + 1}`] : []))
  return found.length > (SHIPPED[file] ?? 0) ? found : []
}

function main() {
  // -I leaves binary files out; -l with an empty pattern lists every text file.
  const files = execFileSync('git', ['grep', '-Il', '', '--', ...APPS], { encoding: 'utf8' })
  const found = files
    .trim()
    .split('\n')
    .flatMap((file) => privateLines(file, readFileSync(file, 'utf8')))
  if (found.length === 0) return
  console.error('A sample or a comment names the owner or a private place. Use an invented one:')
  for (const line of found) console.error(`  ${line}`)
  process.exitCode = 1
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) main()
