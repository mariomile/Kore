import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { cleanup, render } from 'vitest-browser-react'
import { AGENT_SHOW_TYPING_GRACE_MS } from '@kore/core'
import { agentShowStore } from '@/lib/agent-presence'
import { AgentShowNavigator } from './agent-show-navigator'

const navigate = vi.fn()
const route: { kind: string } = { kind: 'today' }
vi.mock('@/routing/router', () => ({ useRouter: () => ({ route, navigate }) }))

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'Date'] })
})

afterEach(async () => {
  await cleanup()
  vi.useRealTimers()
  navigate.mockClear()
})

function show(path: string): void {
  agentShowStore.request({
    agent: 'Claude Code',
    kind: 'show',
    path,
    passages: ['- ship it'],
    atMs: Date.now(),
  })
}

it('opens the note an agent shows and lights it', async () => {
  await render(<AgentShowNavigator />)
  show('notes/plan.md')
  expect(navigate).toHaveBeenCalledWith({ kind: 'note', path: 'notes/plan.md' })
  expect(agentShowStore.shownIn('notes/plan.md')?.agent).toBe('Claude Code')
})

it('waits for the user to stop typing before it switches', async () => {
  await render(<AgentShowNavigator />)
  document.dispatchEvent(new KeyboardEvent('keydown', { key: 'a' }))
  show('notes/later.md')
  expect(navigate).not.toHaveBeenCalled()
  vi.advanceTimersByTime(AGENT_SHOW_TYPING_GRACE_MS - 500)
  document.dispatchEvent(new KeyboardEvent('keydown', { key: 'b' }))
  vi.advanceTimersByTime(AGENT_SHOW_TYPING_GRACE_MS - 100)
  expect(navigate).not.toHaveBeenCalled()
  vi.advanceTimersByTime(200)
  expect(navigate).toHaveBeenCalledWith({ kind: 'note', path: 'notes/later.md' })
})

it('puts the highlight away once the user leaves the note', async () => {
  const screen = await render(<AgentShowNavigator />)
  show('notes/plan.md')
  expect(agentShowStore.shownIn('notes/plan.md')).not.toBeNull()
  route.kind = 'tasks'
  await screen.rerender(<AgentShowNavigator key="moved" />)
  expect(agentShowStore.shownIn('notes/plan.md')).toBeNull()
})
