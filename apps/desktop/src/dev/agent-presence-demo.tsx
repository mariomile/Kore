import { useEffect } from 'react'
import { useApplyNoteEdit } from '@/hooks/use-apply-note-edit'
import type { AgentPresenceEvent } from '@kore/core'
import { agentPresenceStore, agentShowStore } from '@/lib/agent-presence'

/**
 * Dev harness only (`?agentDemo`): scripts what the live channel will say
 * when Claude Code works in the vault through `kore mcp`: it reads the
 * goals note and Sarah's, writes two lines into today's note, then stops.
 * The writes go through the real edit channel, so the open daily updates
 * in place exactly as an outside write would. `?agentDemo=writing` stops
 * mid-write, to look at the caret. `?agentDemo=show` instead has it read a
 * note and show the user a passage of it (`open_note`), the way the feed
 * hands a `show` line to both stores.
 */
const AGENT = 'Claude Code'

function isoToday(): string {
  const now = new Date()
  const pad = (value: number): string => String(value).padStart(2, '0')
  return `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}`
}

export function AgentPresenceDemo(): null {
  const applyNoteEdit = useApplyNoteEdit()
  useEffect(() => {
    const stopAt = new URLSearchParams(window.location.search).get('agentDemo')
    const daily = `daily/${isoToday()}.md`
    const lines = [
      '- Open after the [[Kore V2]] review: confirm the launch date with [[Sarah Chen]]',
      '+ [ ] Send Sarah the beta feedback summary before Friday',
    ]
    const read = (path: string, title: string): void =>
      agentPresenceStore.apply({ agent: AGENT, kind: 'read', path, title, atMs: Date.now() })
    const write = (line: string): void => {
      const newText = `${line}\n`
      void applyNoteEdit(daily, { oldText: '', newText }).then(() =>
        agentPresenceStore.apply({
          agent: AGENT,
          kind: 'write',
          path: daily,
          lines: [line],
          undo: { oldText: newText, newText: '' },
          atMs: Date.now(),
        }),
      )
    }
    const show = (event: AgentPresenceEvent): void => {
      agentPresenceStore.apply(event)
      agentShowStore.request(event)
    }
    if (stopAt === 'show') {
      const note = 'notes/local-first-software.md'
      return runScript([
        [1500, () => read(note, 'Local-first software')],
        [
          3000,
          () =>
            show({
              agent: AGENT,
              kind: 'show',
              path: note,
              passages: [
                'Seven ideals for software that keeps data on the device and syncs\nwithout a server owning it.',
              ],
              atMs: Date.now(),
            }),
        ],
      ])
    }
    const script: [number, () => void][] = [
      [1500, () => read('notes/quarterly-goals.md', 'Quarterly Goals')],
      [3200, () => read('notes/sarah-chen.md', 'Sarah Chen')],
      [4800, () => read(daily, 'Today')],
      [6200, () => write(lines[0]!)],
      [7600, () => write(lines[1]!)],
    ]
    if (stopAt !== 'writing') {
      script.push([
        9400,
        () => agentPresenceStore.apply({ agent: AGENT, kind: 'done', atMs: Date.now() }),
      ])
    }
    return runScript(script)
  }, [applyNoteEdit])
  return null
}

/** Play `[atMs, step]` pairs from now; returns the cleanup. */
function runScript(script: readonly [number, () => void][]): () => void {
  const startedAt = Date.now()
  let next = 0
  const clock = setInterval(() => {
    while (next < script.length && Date.now() - startedAt >= script[next]![0]) {
      script[next]![1]()
      next += 1
    }
    if (next === script.length) {
      clearInterval(clock)
    }
  }, 100)
  return () => clearInterval(clock)
}
