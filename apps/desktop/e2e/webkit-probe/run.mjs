// Temporary probe: serves the bench bundle and runs the WebKit / Chromium measurements one after the other.
import { spawn, spawnSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
const APP_DIR = fileURLToPath(new URL('../..', import.meta.url))
const HERE = fileURLToPath(new URL('.', import.meta.url))
const PORT = process.env.PROBE_PORT ?? '5198'
const BASE = `http://127.0.0.1:${PORT}/`
const server = spawn('pnpm', ['exec', 'vite', 'preview', '--outDir', 'node_modules/.cache/perf-prof', '--port', PORT, '--strictPort', '--host', '127.0.0.1'], { cwd: APP_DIR, stdio: 'ignore', detached: true })
const stop = () => { try { process.kill(-server.pid, 'SIGTERM') } catch {} }
process.on('exit', stop)
for (let i = 0; i < 120; i++) { try { if ((await fetch(BASE)).ok) break } catch {} await new Promise((r) => setTimeout(r, 500)) }
const steps = [
  ['env.mjs', { ENGINE: 'webkit' }],
  ['scroll-probe.mjs', { ENGINE: 'webkit' }],
  ['scroll-probe.mjs', { ENGINE: 'webkit', PX: '0.97', NOTES: 'long,work120', SPEEDS: 'medium:30,fast:120' }],
  ['scroll-probe.mjs', { ENGINE: 'chromium' }],
]
const only = process.env.PROBE_ONLY
for (const [file, env] of steps) {
  if (only && !file.includes(only)) continue
  console.log(`\n\n================================================================ ${file} ${JSON.stringify(env)}`)
  const t = Date.now()
  const r = spawnSync('node', [HERE + file], { cwd: HERE, env: { ...process.env, BASE, ...env }, stdio: 'inherit', timeout: 9 * 60 * 1000 })
  console.log(`---- ${file} done in ${Math.round((Date.now() - t) / 1000)} s, status ${r.status}${r.error ? ' ' + r.error.message : ''}`)
}
stop()
process.exit(0)
