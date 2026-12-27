import { globSync, readFileSync } from 'node:fs'
import { join, relative } from 'node:path'
import { expect, test } from 'vitest'

// Settings that no other test reads: with one of them wrong everything is
// green here and the installed app is broken.
const app = join(import.meta.dirname, '..')
const read = (file) => readFileSync(join(app, file), 'utf8')

test('a note can frame YouTube, X and any web page in the installed app', () => {
  const { csp } = JSON.parse(read('src-tauri/tauri.conf.json')).app.security
  const frames = /frame-src ([^;]*)/.exec(csp)?.[1].split(' ')
  expect(frames).toEqual(expect.arrayContaining(["'self'", 'kore-asset:', 'https:']))
})

test('light-dark() colors reach WebKit as written', () => {
  const [, major, minor] = /cssTarget: 'safari(\d+)\.(\d+)'/.exec(read('vite.config.ts'))
  expect(Number(major) * 100 + Number(minor)).toBeGreaterThanOrEqual(1705)
})

test('the dev build never opens the installed app’s vaults and keys', () => {
  const shipped = JSON.parse(read('src-tauri/tauri.conf.json')).identifier
  expect(JSON.parse(read('src-tauri/tauri.dev.conf.json')).identifier).not.toBe(shipped)
  const flavor = read('src-tauri/src/flavor.rs')
  expect(flavor).toMatch(/config_dir: "kore-dev"/)
  expect(flavor).toMatch(/keychain_service: "kore-dev"/)
})

test('the iPhone app adopts scenes only on the SDK that asks for them', () => {
  // In the file, the manifest crashes a build from an older SDK at launch.
  const project = read('src-tauri/ios.project.yml')
  expect(project).not.toMatch(/^\s*UIApplicationSceneManifest:/m)
  expect(project).toContain('adopt-scene-lifecycle.sh')
  // Tauri's own tao loses the scene's configuration under that SDK.
  expect(read('../../Cargo.toml')).toMatch(/^tao = \{ path = "crates\/vendor\/tao" \}$/m)
})

test('the window stays hidden until it stands where it was left', () => {
  // The window-state plugin moves it, then shows it: shown before, it jumps.
  for (const flavor of ['', '.macos', '.beta', '.dev']) {
    const { windows } = JSON.parse(read(`src-tauri/tauri${flavor}.conf.json`)).app
    expect(windows[0].visible, flavor).toBe(false)
  }
})

test('a dialog’s own width wins at every window size', () => {
  // `max-w-none` on a dialog doesn't undo a default behind a breakpoint.
  expect(read('src/components/ui/dialog.tsx')).not.toMatch(/'[^'\n]*\b(?:sm|md|lg):max-w-[^'\n]*'/)
})

test('the editor’s own styles come in once, under ours', () => {
  // Imported by a component they arrive last and win over the app's.
  const importers = globSync('src/**/*.{ts,tsx,css}', { cwd: app, withFileTypes: true })
    .filter((entry) => entry.isFile())
    .map((entry) => relative(app, join(entry.parentPath, entry.name)))
    .filter((file) => /import ['"]@meowdown\/[\w/]+\.css['"]/.test(read(file)))
  expect(importers).toEqual([join('src', 'styles', 'index.css')])
})
