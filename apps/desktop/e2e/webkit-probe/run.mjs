// Temporary probe (removed before the PR): serves the bench bundle of this
// branch ("after") and of master ("before", PROBE_BEFORE_DIR) and runs the
// focus and menu measurements on both, in WebKit, on the same machine.
import { spawn, spawnSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
const APP_DIR = fileURLToPath(new URL('../..', import.meta.url))
const HERE = fileURLToPath(new URL('.', import.meta.url))
const PORT = 5198
const builds = [
  { label: 'before', dir: process.env.PROBE_BEFORE_DIR, port: PORT + 1 },
  { label: 'after', dir: 'node_modules/.cache/perf-prof', port: PORT },
]
const servers = []
const stop = () => {
  for (const server of servers) {
    try {
      process.kill(-server.pid, 'SIGTERM')
    } catch {}
  }
}
process.on('exit', stop)
for (const build of builds) {
  build.base = `http://127.0.0.1:${build.port}/`
  servers.push(
    spawn('pnpm', ['exec', 'vite', 'preview', '--outDir', build.dir, '--port', String(build.port), '--strictPort', '--host', '127.0.0.1'], {
      cwd: APP_DIR,
      stdio: 'ignore',
      detached: true,
    }),
  )
  for (let i = 0; i < 120; i++) {
    try {
      if ((await fetch(build.base)).ok) break
    } catch {}
    await new Promise((r) => setTimeout(r, 500))
  }
}
const steps = [
  ['focus-bisect.mjs', { ONLY: 'baseline,focusWithin' }],
  ['menus-probe.mjs', { TARGETS: 'long', MENUS: 'tabs,block,folder', REPEAT: '3' }],
  ['focus-bisect.mjs', { ONLY: 'baseline' }],
  ['row-reveal.mjs', {}, ['after']],
]
for (const [file, env, on] of steps) {
  for (const build of builds) {
    if (on && !on.includes(build.label)) continue
    console.log(`\n\n======================================== ${build.label.toUpperCase()}: ${file} ${JSON.stringify(env)}`)
    const t = Date.now()
    const r = spawnSync('node', [HERE + file], {
      cwd: HERE,
      env: { ...process.env, ENGINE: 'webkit', BASE: build.base, ...env },
      stdio: 'inherit',
      timeout: 9 * 60 * 1000,
    })
    console.log(`---- ${build.label}: ${file} done in ${Math.round((Date.now() - t) / 1000)} s, status ${r.status}${r.error ? ' ' + r.error.message : ''}`)
  }
}
stop()
process.exit(0)
