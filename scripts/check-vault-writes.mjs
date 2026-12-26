// Keeps every writer of a vault file in its turn (Vault/WriteTurn.swift).
//
// A note has many writers: the editor's saves, sync, a ticked task, a capture.
// One that reads a note and writes it back on its own puts the old text over
// what another wrote in between. `Vault.edit`, `change`, `save` and `rewrite`
// hold the file's turn from the read to the write; a plain
// `text.write(to: vault.url(for: path))` doesn't. Nor does a `change` that
// never looks at what the file holds (`{ _ in text }`).
//
//   node scripts/check-vault-writes.mjs [folder ...]
import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'

const APPS = ['apps/ios-native/KoreNative', 'apps/macos-native/KoreMac']

/** Files that write by path with nobody else to wait for, and why. */
const ALONE = new Map([
  ['apps/ios-native/KoreNative/Vault/WriteTurn.swift', 'holds the turn'],
  [
    'apps/ios-native/KoreNative/Vault/Vault.swift',
    'holds the turn, or makes a file under a free name',
  ],
  ['apps/ios-native/KoreNative/Vault/VaultLayout.swift', 'makes a file under a free name'],
  ['apps/ios-native/KoreNative/Vault/TemplateFiles.swift', 'makes a file under a free name'],
  ['apps/ios-native/KoreNative/Perf/StoreBench.swift', 'a bench'],
  ['apps/macos-native/KoreMac/App/Bench.swift', 'a bench'],
  ['apps/macos-native/KoreMac/App/Snapshot.swift', 'a bench'],
  ['apps/macos-native/KoreMac/App/Bench.swift', 'a bench: writes as another device would'],
  ['apps/macos-native/KoreMac/UI/CanvasPages.swift', 'makes a file under a free name'],
])

const DIRECT = /\.write\(\s*to: (?:\w+\.)*url\(for:|\bchange(?:File)?\([^{}]*\)\s*\{\s*_ in\b/g

/** The lines of `source` that write a vault file outside its turn, or unread. */
export function directWrites(source) {
  const code = source.replaceAll(/\/\/[^\n]*/g, (comment) => ' '.repeat(comment.length))
  return [...code.matchAll(DIRECT)].map((match) => code.slice(0, match.index).split('\n').length)
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const folders = process.argv.slice(2)
  const files = execFileSync('git', ['ls-files', '--', ...(folders.length > 0 ? folders : APPS)], {
    encoding: 'utf8',
  })
    .split('\n')
    .filter((file) => file.endsWith('.swift') && !ALONE.has(file))
  const direct = files.flatMap((file) =>
    directWrites(readFileSync(file, 'utf8')).map((line) => `${file}:${line}`),
  )
  if (direct.length > 0) {
    console.error(
      `${direct.join('\n')}\n\nWrite a vault file with Vault.edit, change or save: they hold its turn from the read to the write, and decide from what the file holds, so another writer's lines stay.`,
    )
    process.exit(1)
  }
  console.log(`check-vault-writes: ${files.length} files write in their turn.`)
}
