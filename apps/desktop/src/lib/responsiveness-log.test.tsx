import { setBridge } from '@kore/core'
import { afterAll, beforeAll, expect, it, vi } from 'vitest'
import { installResponsivenessLog, noteArrived } from './responsiveness-log'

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

/**
 * The lines on how long `what` took, written after the first `skip` lines. A
 * busy machine can add a line of its own on a frozen screen between them.
 */
function linesAbout(what: 'a key' | 'a note', skip: number): string[] {
  return loggedLines()
    .slice(skip)
    .filter((line) => line.startsWith(`lag: ${what} took`))
}

function nextFrame(): Promise<void> {
  return new Promise((resolve) => requestAnimationFrame(() => resolve()))
}

/** Long enough for a line that was going to be written to be there. */
function settle(): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, 150))
}

/** A note's pane on the page, with `chars` characters in its editor. */
function notePane(chars: number): HTMLElement {
  const pane = document.createElement('div')
  const editor = document.createElement('div')
  editor.className = 'ProseMirror'
  editor.textContent = 'x'.repeat(chars)
  pane.append(editor)
  document.body.append(pane)
  return pane
}

/** A click somewhere on the page, `ago` milliseconds back. */
function click(ago = 0): void {
  const event = new MouseEvent('click', { bubbles: true })
  if (ago > 0) {
    Object.defineProperty(event, 'timeStamp', { value: performance.now() - ago })
  }
  document.body.dispatchEvent(event)
}

/** Leave Kore's window, which writes the summary of the use so far. */
function hideWindow(): void {
  const hidden = vi.spyOn(document, 'hidden', 'get').mockReturnValue(true)
  document.dispatchEvent(new Event('visibilitychange'))
  hidden.mockRestore()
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
  const before = loggedLines().length

  editor.dispatchEvent(new KeyboardEvent('keydown', { key: 'a', bubbles: true }))
  blockFor(150)

  await vi.waitFor(() => {
    expect(linesAbout('a key', before)).toEqual([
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
  expect(linesAbout('a key', before)).toEqual([])
})

it('logs a freeze that outlasts the watch on the frames', async () => {
  const before = loggedLines().length
  window.dispatchEvent(new WheelEvent('wheel', { deltaY: 40 }))
  await nextFrame()
  await nextFrame()
  blockFor(1100)

  await vi.waitFor(() => {
    expect(loggedLines().slice(before)).toContainEqual(
      expect.stringMatching(/^lag: the screen froze for 1\d{3} ms while scrolling$/),
    )
  })
})

it('logs a note that was slow to open, from the click that asked for it', async () => {
  const pane = notePane(2000)
  const before = loggedLines().length

  click()
  blockFor(120)
  noteArrived(pane)

  await vi.waitFor(() => {
    expect(linesAbout('a note', before)).toEqual([
      expect.stringMatching(/^lag: a note took \d{3} ms to open \(2,000 chars\)$/),
    ])
  })
  pane.remove()
})

it('times one note per click: the first that is seen', async () => {
  const behind = notePane(10)
  behind.style.opacity = '0'
  const opened = notePane(20)
  const other = notePane(30)
  const before = loggedLines().length

  click()
  blockFor(120)
  noteArrived(behind)
  noteArrived(opened)
  noteArrived(other)
  await vi.waitFor(() => {
    expect(linesAbout('a note', before)).toHaveLength(1)
  })
  await settle()
  expect(linesAbout('a note', before)).toEqual([expect.stringMatching(/\(20 chars\)$/)])

  // A note arriving again in its pane has only made its editor anew.
  click()
  blockFor(120)
  noteArrived(opened)
  await settle()
  expect(linesAbout('a note', before)).toHaveLength(1)

  for (const pane of [behind, opened, other]) {
    pane.remove()
  }
})

it('does not time a note that no recent click or key asked for', async () => {
  const pane = notePane(40)
  const before = loggedLines().length

  click(6000)
  noteArrived(pane)
  await settle()

  expect(linesAbout('a note', before)).toEqual([])
  pane.remove()
})

it('sums up how smoothly the page scrolled when the window is left', async () => {
  for (let frame = 0; frame < 6; frame += 1) {
    window.dispatchEvent(new Event('scroll'))
    if (frame === 3) {
      // Under a freeze, yet long enough to cost a frame on any display.
      blockFor(45)
    }
    await nextFrame()
  }
  const before = loggedLines().length
  hideWindow()

  const summary = await vi.waitFor(() => {
    const line = loggedLines()
      .slice(before)
      .find((entry) => entry.startsWith('responsiveness, last 1 min: '))
    expect(line).toBeDefined()
    return line ?? ''
  })
  const scroll = /scrolled 1 s in (\d+) frames, (\d+) over 20 ms, worst (\d+) ms/.exec(summary)
  const [frames, slow, worst] = (scroll ?? []).slice(1).map(Number)
  expect(frames).toBeGreaterThanOrEqual(5)
  expect(slow).toBeGreaterThanOrEqual(1)
  expect(worst).toBeGreaterThanOrEqual(30)
  expect(summary).toMatch(/\d+ note opens median \d+ ms/)
})
