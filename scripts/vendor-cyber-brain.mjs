#!/usr/bin/env node
// Copy the cyber-brain kit Kore ships (crates/kit-script/kit/) from a
// cyber-brain checkout: `node scripts/vendor-cyber-brain.mjs ../cyber-brain`.
// Kore installs and upgrades a vault's kit from this copy ("Update memory"),
// so it holds exactly what `brain.mjs upgrade` reads: the script, the
// skills, the brain template and the SPEC. Never edit the copy by hand.
import { cpSync, existsSync, mkdirSync, readFileSync, rmSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { execFileSync } from 'node:child_process'

const source = resolve(process.argv[2] ?? '../cyber-brain')
const root = execFileSync('git', ['rev-parse', '--show-toplevel'], { encoding: 'utf8' }).trim()
const target = join(root, 'crates', 'kit-script', 'kit')
const PARTS = ['scripts/brain.mjs', 'scripts/core.mjs', 'SPEC.md', 'skills', 'templates/brain']

if (!existsSync(join(source, 'templates', 'brain', 'AGENTS.md'))) {
  console.error(`${source} is not a cyber-brain checkout`)
  process.exit(1)
}
rmSync(target, { recursive: true, force: true })
for (const part of PARTS) {
  mkdirSync(join(target, part, '..'), { recursive: true })
  cpSync(join(source, part), join(target, part), { recursive: true })
}
const version = /KIT_VERSION = "([^"]+)"/.exec(
  readFileSync(join(target, 'scripts', 'brain.mjs'), 'utf8'),
)?.[1]
console.log(`vendored cyber-brain ${version} into crates/kit-script/kit`)
