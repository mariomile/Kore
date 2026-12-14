// WebKit inspector access for Playwright: capture server-side WKSession objects as they are constructed.
import { createRequire } from 'node:module'
const require = createRequire(import.meta.url)
const events = require('events')
export const sessions = []
const orig = events.EventEmitter.prototype.setMaxListeners
events.EventEmitter.prototype.setMaxListeners = function (...args) {
  if (this.constructor?.name === 'WKSession') sessions.push(this)
  return orig.apply(this, args)
}
export const pageSession = () => sessions.findLast((s) => typeof s.sessionId === 'string' && s.sessionId.startsWith('page-') && !s.isDisposed())

/** Record a WebKit timeline + JS samples around `action`. Returns { records, samples }. */
export async function profile(action, { settle } = {}) {
  const s = pageSession()
  const records = []
  let samples = null
  const onRecord = (e) => records.push(e.record)
  const done = new Promise((resolve) => s.once('ScriptProfiler.trackingComplete', (e) => { samples = e.samples?.stackTraces ?? []; resolve() }))
  s.on('Timeline.eventRecorded', onRecord)
  await s.send('Timeline.enable').catch(() => {})
  await s.send('ScriptProfiler.startTracking', { includeSamples: true })
  await s.send('Timeline.start', { maxCallStackDepth: 0 })
  const result = await action()
  if (settle) await settle()
  await s.send('Timeline.stop')
  await s.send('ScriptProfiler.stopTracking')
  await Promise.race([done, new Promise((r) => setTimeout(r, 5000))])
  s.off('Timeline.eventRecorded', onRecord)
  return { records, samples: samples ?? [], result }
}

/** Flatten timeline records (seconds) into {type, start, end, data, depth}. */
export function flatten(records, depth = 0, out = []) {
  for (const r of records) {
    out.push({ type: r.type, start: r.startTime * 1000, end: (r.endTime ?? r.startTime) * 1000, data: r.data, depth })
    if (r.children) flatten(r.children, depth + 1, out)
  }
  return out
}
