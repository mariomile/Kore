import { setBridge } from '@kore/core'
import { afterAll, beforeAll, expect, it, vi } from 'vitest'
import { installResponsivenessLog } from './responsiveness-log'

vi.mock('@/lib/platform', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@/lib/platform')>()),
  isNativeShell: () => true,
}))
// The native shell is on, so pin the window role instead of reading Tauri's
// window metadata, which the test browser does not have.
vi.mock('@/lib/windows/window-role', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@/lib/windows/window-role')>()),
  isMainWindow: () => true,
}))

const invoke = vi.fn()

/** Hold the thread like a slow editor transaction would. */
function blockFor(ms: number): void {
  const until = performance.now() + ms
  while (performance.now() < until) {
    // busy
  }
}

/** The lines written to the local log so far. */
function loggedLines(): string[] {
  return invoke.mock.calls
    .filter(([command]) => command === 'log_webview')
    .map(([, args]) => (args as { message: string }).message)
}

beforeAll(() => {
  invoke.mockResolvedValue(null)
  setBridge({ invoke, listen: () => Promise.resolve(() => undefined) })
  installResponsivenessLog()
})

afterAll(() => {
  setBridge(null)
})

it('logs a key that reached the screen late, with the size of the note', async () => {
  const editor = document.createElement('div')
  editor.className = 'ProseMirror'
  editor.contentEditable = 'true'
  editor.textContent = 'x'.repeat(1234)
  document.body.append(editor)

  editor.dispatchEvent(new KeyboardEvent('keydown', { key: 'a', bubbles: true }))
  blockFor(150)

  await vi.waitFor(() => {
    expect(loggedLines()).toEqual([
      expect.stringMatching(
        /^lag: a key took \d+ ms to reach the screen in a note \(1,234 chars\)$/,
      ),
    ])
  })
  editor.remove()
})

it('stays quiet for a key that reached the screen in time', async () => {
  const before = loggedLines().length
  document.body.dispatchEvent(new KeyboardEvent('keydown', { key: 'b', bubbles: true }))
  await new Promise((resolve) => setTimeout(resolve, 200))
  expect(loggedLines()).toHaveLength(before)
})
