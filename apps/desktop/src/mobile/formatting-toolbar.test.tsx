import { cleanup, render } from 'vitest-browser-react'
import { page } from 'vitest/browser'
import { afterEach, describe, expect, it, vi } from 'vitest'
import {
  clearFormattingToolbar,
  publishFormattingToolbar,
  registerMobileTagPicker,
  type FormattingToolbar,
} from '@/editor/formatting-toolbar-store'
import { pickFiles } from '@/lib/pick-files'
import { fireEvent } from '@/test-utils/fire-event'
import { MobileFormattingToolbar } from './formatting-toolbar'
import { act } from '@/test-utils/act'

vi.mock('@/lib/haptics', () => ({ haptic: vi.fn() }))
vi.mock('@/lib/pick-files', () => ({ pickFiles: vi.fn(async () => []) }))

function makeToolbar(
  capabilities: Partial<FormattingToolbar['capabilities']> = {},
): FormattingToolbar {
  return {
    capabilities: {
      canIndent: true,
      canDedent: true,
      canMoveUp: true,
      canMoveDown: true,
      canAttachFiles: true,
      canLinkSelection: false,
      ...capabilities,
    },
    commands: {
      cycleBulletOrderedList: vi.fn(),
      cycleCheckableList: vi.fn(),
      indent: vi.fn(),
      dedent: vi.fn(),
      moveUp: vi.fn(),
      moveDown: vi.fn(),
      insertTrigger: vi.fn(),
      linkSelection: vi.fn(),
      dismissKeyboard: vi.fn(),
      attachFiles: vi.fn(),
      scrollCaretIntoView: vi.fn(),
    },
  }
}

const owner = Symbol('toolbar-test')

afterEach(() => {
  cleanup()
  clearFormattingToolbar(owner)
  vi.clearAllMocks()
})

describe('MobileFormattingToolbar', () => {
  it('renders nothing while no editor is focused (the search keyboard case)', async () => {
    const view = await render(<MobileFormattingToolbar />)
    expect(view.container.firstChild).toBeNull()
  })

  it('keeps Hide keyboard on screen however many buttons stand before it', async () => {
    await render(
      <div data-testid="phone" style={{ width: 320 }}>
        <MobileFormattingToolbar />
      </div>,
    )
    await act(() => publishFormattingToolbar(owner, makeToolbar()))
    const phone = page.getByTestId('phone').element().getBoundingClientRect()
    const hide = page
      .getByRole('button', { name: 'Hide keyboard' })
      .element()
      .getBoundingClientRect()
    expect(hide.left).toBeGreaterThanOrEqual(phone.left)
    expect(hide.right).toBeLessThanOrEqual(phone.right)
  })

  it('renders V1 item order plus the dismiss button, with canExec-driven enablement', async () => {
    const toolbar = makeToolbar({ canDedent: false, canMoveUp: false })
    await render(<MobileFormattingToolbar />)
    await act(() => publishFormattingToolbar(owner, toolbar))

    const buttons = page.getByRole('button').elements()
    expect(buttons.map((button) => button.getAttribute('aria-label'))).toEqual([
      'Slash command',
      'Cycle list style',
      'Cycle checklist and task',
      'Link note',
      'Add tag',
      'Outdent',
      'Indent',
      'Move up',
      'Move down',
      'Insert image',
      'Hide keyboard',
    ])
    await expect.element(page.getByRole('button', { name: 'Outdent' })).toBeDisabled()
    await expect.element(page.getByRole('button', { name: 'Move up' })).toBeDisabled()
    await expect.element(page.getByRole('button', { name: 'Indent' })).toBeEnabled()
  })

  it('never lets a tap move focus out of the editor', async () => {
    await render(<MobileFormattingToolbar />)
    await act(() => publishFormattingToolbar(owner, makeToolbar()))

    const bullet = page.getByRole('button', { name: 'Cycle list style' })
    // fireEvent returns false when a handler called preventDefault — the
    // contract that keeps the editor focused (and the keyboard up) mid-tap.
    expect(fireEvent.pointerDown(bullet)).toBe(false)
    expect(fireEvent.mouseDown(bullet)).toBe(false)
  })

  it('routes taps to the published commands', async () => {
    const toolbar = makeToolbar()
    await render(<MobileFormattingToolbar />)
    await act(() => publishFormattingToolbar(owner, toolbar))

    fireEvent.click(page.getByRole('button', { name: 'Cycle list style' }))
    expect(toolbar.commands.cycleBulletOrderedList).toHaveBeenCalledOnce()

    fireEvent.click(page.getByRole('button', { name: 'Cycle checklist and task' }))
    expect(toolbar.commands.cycleCheckableList).toHaveBeenCalledOnce()

    fireEvent.click(page.getByRole('button', { name: 'Link note' }))
    expect(toolbar.commands.insertTrigger).toHaveBeenCalledWith('[[')

    fireEvent.click(page.getByRole('button', { name: 'Add tag' }))
    expect(toolbar.commands.insertTrigger).toHaveBeenCalledWith('#')

    fireEvent.click(page.getByRole('button', { name: 'Slash command' }))
    expect(toolbar.commands.insertTrigger).toHaveBeenCalledWith('/')

    fireEvent.click(page.getByRole('button', { name: 'Hide keyboard' }))
    expect(toolbar.commands.dismissKeyboard).toHaveBeenCalledOnce()
  })

  it('links the selected text instead of typing [[ while text is selected', async () => {
    const toolbar = makeToolbar({ canLinkSelection: true })
    await render(<MobileFormattingToolbar />)
    await act(() => publishFormattingToolbar(owner, toolbar))
    fireEvent.click(page.getByRole('button', { name: 'Link selection' }))
    expect(toolbar.commands.linkSelection).toHaveBeenCalledOnce()
    expect(toolbar.commands.insertTrigger).not.toHaveBeenCalled()
  })

  it('opens the native tag picker instead of inserting # when an active note registers one', async () => {
    const openTagPicker = vi.fn()
    const toolbar = makeToolbar()
    const unregister = registerMobileTagPicker(Symbol('note'), openTagPicker)
    try {
      await render(<MobileFormattingToolbar />)
      await act(() => publishFormattingToolbar(owner, toolbar))

      fireEvent.click(page.getByRole('button', { name: 'Add tag' }))
      expect(openTagPicker).toHaveBeenCalledOnce()
      expect(toolbar.commands.insertTrigger).not.toHaveBeenCalled()
    } finally {
      unregister()
    }
  })

  it('hides the image button for an editor that cannot persist files', async () => {
    await render(<MobileFormattingToolbar />)
    await act(() => publishFormattingToolbar(owner, makeToolbar({ canAttachFiles: false })))

    expect(page.getByRole('button', { name: 'Insert image' }).query()).toBeNull()
  })

  it('hands the picked images to the editor', async () => {
    const picked = [new File(['png'], 'photo.png', { type: 'image/png' })]
    vi.mocked(pickFiles).mockResolvedValueOnce(picked)
    const toolbar = makeToolbar()
    await render(<MobileFormattingToolbar />)
    await act(() => publishFormattingToolbar(owner, toolbar))

    fireEvent.click(page.getByRole('button', { name: 'Insert image' }))

    expect(pickFiles).toHaveBeenCalledWith({ accept: 'image/*', multiple: true })
    await vi.waitFor(() => {
      expect(toolbar.commands.attachFiles).toHaveBeenCalledWith(picked)
    })
  })
})
