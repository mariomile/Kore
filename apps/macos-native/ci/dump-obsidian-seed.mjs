// Writes Tauri's `?seed=obsidian` vault (apps/desktop/src/dev/seed-obsidian-vault.ts,
// the performance gate's vault) to a folder, byte for byte, for Kore Native's bench.
// node --experimental-strip-types dump-obsidian-seed.mjs <seed.ts> <out-dir>
import { mkdirSync, writeFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'

const [seedPath, outDir] = process.argv.slice(2)
const { seedObsidianVaultFiles } = await import(pathToFileURL(resolve(seedPath)).href)
const files = seedObsidianVaultFiles()
for (const [path, text] of Object.entries(files)) {
  const target = join(outDir, path)
  mkdirSync(dirname(target), { recursive: true })
  writeFileSync(target, text)
}
console.log(`wrote ${Object.keys(files).length} files to ${outDir}`)
