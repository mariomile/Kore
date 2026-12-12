// Temporary probe: serves the bench bundle of this branch ("after") and, when PROBE_BEFORE_DIR names one, the
// bundle of master ("before"), and runs every WebKit measurement on both, one after the other.
import { spawn, spawnSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
const APP_DIR = fileURLToPath(new URL('../..', import.meta.url))
const HERE = fileURLToPath(new URL('.', import.meta.url))
const PORT = Number(process.env.PROBE_PORT ?? 5198)
const builds = [
  ...(process.env.PROBE_BEFORE_DIR
    ? [{ label: 'before', dir: process.env.PROBE_BEFORE_DIR, port: PORT + 1 }]
    : []),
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
    spawn(
      'pnpm',
      [
        'exec',
        'vite',
        'preview',
        '--outDir',
        build.dir,
        '--port',
        String(build.port),
        '--strictPort',
        '--host',
        '127.0.0.1',
      ],
      { cwd: APP_DIR, stdio: 'ignore', detached: true },
    ),
  )
  for (let i = 0; i < 120; i++) {
    try {
      if ((await fetch(build.base)).ok) break
    } catch {}
    await new Promise((r) => setTimeout(r, 500))
  }
}
const SCROLL = { STEPS: '400', THRESH: '40', SHOW: '3' }
const steps = [
  ['env.mjs', { ENGINE: 'webkit' }, ['after']],
  ['hitch-probe.mjs', { TARGETS: 'long,work120,prose120', ...SCROLL }],
  ['hitch-probe.mjs', { TARGETS: 'long,work120', CARET: '1', ...SCROLL }],
  ['hitch-probe.mjs', { TARGETS: 'long,work120,prose120', ...SCROLL }],
  ['hitch-probe.mjs', { TARGETS: 'daily', ...SCROLL }],
  ['warm-poll.mjs', { ENGINE: 'webkit' }],
  ['arrival-frames.mjs', { ENGINE: 'webkit' }],
  ['mobile-arrival.mjs', { ENGINE: 'webkit' }],
]
const only = process.env.PROBE_ONLY
for (const [file, env, on] of steps) {
  if (only && !file.includes(only)) continue
  for (const build of builds) {
    if (on && !on.includes(build.label)) continue
    console.log(
      `\n\n================================================================ ${build.label.toUpperCase()}: ${file} ${JSON.stringify(env)}`,
    )
    const t = Date.now()
    const r = spawnSync('node', [HERE + file], {
      cwd: HERE,
      env: { ...process.env, BASE: build.base, LABEL: build.label.toUpperCase(), ...env },
      stdio: 'inherit',
      timeout: 9 * 60 * 1000,
    })
    console.log(
      `---- ${build.label}: ${file} done in ${Math.round((Date.now() - t) / 1000)} s, status ${r.status}${r.error ? ' ' + r.error.message : ''}`,
    )
  }
}
stop()
process.exit(0)
