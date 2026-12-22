// The network probe in a plain browser: once with nothing around it, to know
// that the probe and the listener work, and once under the page's policy
// (LivePageFrame.policy) alone. The run that counts is the app's own
// (KoreMacUITests), with every lock on and in WebKit; this one is quick and
// runs anywhere.
//
//   node in-browser.mjs            (Chromium; PROBE_ENGINE=webkit where installed)
import { spawn } from 'node:child_process'
import { mkdtempSync, readFileSync } from 'node:fs'
import { createServer } from 'node:http'
import { createRequire } from 'node:module'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

const playwright = createRequire(import.meta.url)('playwright')
const here = import.meta.dirname
const read = (path) => readFileSync(join(here, path), 'utf8')
const PORT = 8973
const seen = join(mkdtempSync(join(tmpdir(), 'probe-')), 'seen.jsonl')

const swift = read('../../KoreNative/LivePages/LivePageFrame.swift')
const policy = [...swift.match(/static let policy = \[([\s\S]*?)\]\.joined/)[1].matchAll(/"([^"]+)"/g)].map((m) => m[1]).join('; ')
const probe = read('probe.html')
const leaving = [...probe.match(/const leaving = \{([\s\S]*?)\n\}/)[1].matchAll(/^ {2}'?([\w-]+)'?:/gm)].map((m) => m[1])

const listener = spawn('python3', [join(here, 'listen.py'), String(PORT), seen], { stdio: ['ignore', 'pipe', 'inherit'] })
await new Promise((ready) => listener.stdout.once('data', ready))
const browser = await playwright[process.env.PROBE_ENGINE ?? 'chromium'].launch()

// Served for real: a browser keeps an intercepted page away from loopback.
let headers = {}
const server = createServer((request, response) => {
  const way = new URL(request.url, 'http://localhost').searchParams.get('way')
  response.writeHead(way ? 200 : 404, { 'content-type': 'text/html', ...headers })
  response.end(way ? probe.replaceAll('{{PORT}}', PORT).replaceAll('{{WAY}}', way) : '')
})
await new Promise((ready) => server.listen(PORT + 1, '127.0.0.1', ready))

async function reached(withHeaders) {
  headers = withHeaders
  const before = readFileSync(seen, 'utf8').length
  await Promise.all(
    ['all', ...leaving].map(async (way) => {
      const context = await browser.newContext()
      const page = await context.newPage()
      await page.goto(`http://localhost:${PORT + 1}/?way=${way}`).catch(() => {})
      await new Promise((wake) => setTimeout(wake, 5000))
      await context.close()
    }),
  )
  const lines = readFileSync(seen, 'utf8').slice(before).split('\n').filter(Boolean).map((line) => JSON.parse(line))
  return [...new Set(lines.map(({ kind, what }) => (kind === 'udp' ? 'webrtc (udp)' : what.split(' ')[1]?.slice(1) || what)))].sort()
}

const open = await reached({})
const locked = await reached({ 'content-security-policy': policy })
await browser.close()
listener.kill()
server.close()
console.log(`No locks: ${open.length} ways reach the server\n  ${open.join(', ')}`)
console.log(`Policy alone: ${locked.length}\n  ${locked.join(', ') || 'none'}`)
if (open.length < 40) throw new Error('The probe is broken: with no locks it should reach the server in most ways')
// Only the app can turn WebRTC off, refuse a navigation and block what a
// policy does not see (Chromium's speculation rules ignore it).
const appOnly = new Set(['webrtc (udp)', 'speculation', ...leaving])
const leaks = locked.filter((way) => !appOnly.has(way))
if (leaks.length) throw new Error(`Past the policy: ${leaks.join(', ')}`)
