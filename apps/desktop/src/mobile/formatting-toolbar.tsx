import { useEffect, useRef, type ReactElement } from 'react'
import {
  ArrowDown,
  ArrowUp,
  Checklist,
  ChevronDown,
  Hash,
  Image as ImageIcon,
  IndentDecrease,
  IndentIncrease,
  List,
  Slash,
  WikiLink,
} from '@/components/icons'
import { activeMobileTagPicker, useFormattingToolbar } from '@/editor/formatting-toolbar-store'
import { pickFiles } from '@/lib/pick-files'
import { haptic } from '@/lib/haptics'

/**
 * The webview-drawn formatting toolbar (Plan 19, decision 8 — V1's native
 * accessory bar deliberately not ported). It takes the tab bar's slot at the
 * bottom of the shell root while the keyboard is up, which with the root
 * sized to `calc(100dvh - var(--keyboard-height))` puts it exactly on the
 * keyboard's top edge: no fixed positioning, no safe-area math (the keyboard
 * covers the home-indicator region), and hardware keyboards suppress it for
 * free because the plugin reports their overlap as 0.
 *
 * Item set and order are V1's toolbar spec (the porting doc's requirements
 * list) minus AI prediction, which has no v2 substrate yet — plus a dismiss
 * button, which V1 never needed because iOS gives a `contenteditable` no
 * Done key. Renders nothing while no editor is focused: the All-tab search
 * field raises the keyboard too, and formatting buttons would be dead weight
 * there.
 *
 * The dismiss button is pinned outside the scrollable region so it stays
 * visible even when the formatting buttons overflow on narrow screens.
 */
export function MobileFormattingToolbar(): ReactElement | null {
  const toolbar = useFormattingToolbar()
  if (toolbar === null) {
    return null
  }
  const { capabilities, commands } = toolbar
  return (
    <div role="toolbar" aria-label="Formatting" className="flex shrink-0 items-center">
      <div className="flex min-w-0 flex-1 items-center overflow-x-auto px-1">
        <ToolbarButton
          label="Slash command"
          icon={<Slash className="size-5" />}
          onPress={() => commands.insertTrigger('/')}
        />
        <ToolbarButton
          label="Cycle list style"
          icon={<List className="size-5" />}
          onPress={commands.cycleBulletOrderedList}
        />
        <ToolbarButton
          label="Cycle checklist and task"
          icon={<Checklist className="size-5" />}
          onPress={commands.cycleCheckableList}
        />
        {/* With text selected the link button links the selection (Craft's
            select-then-Link); otherwise it types `[[` to link a note. */}
        <ToolbarButton
          label={capabilities.canLinkSelection ? 'Link selection' : 'Link note'}
          icon={<WikiLink className="size-5" />}
          onPress={() =>
            capabilities.canLinkSelection ? commands.linkSelection() : commands.insertTrigger('[[')
          }
        />
        <ToolbarButton
          label="Add tag"
          icon={<Hash className="size-5" />}
          onPress={() => {
            const openTagPicker = activeMobileTagPicker()
            if (openTagPicker !== null) {
              openTagPicker()
            } else {
              commands.insertTrigger('#')
            }
          }}
        />
        <ToolbarButton
          label="Outdent"
          icon={<IndentDecrease className="size-5" />}
          disabled={!capabilities.canDedent}
          onPress={commands.dedent}
        />
        <ToolbarButton
          label="Indent"
          icon={<IndentIncrease className="size-5" />}
          disabled={!capabilities.canIndent}
          onPress={commands.indent}
        />
        <ToolbarButton
          label="Move up"
          repeats
          icon={<ArrowUp className="size-5" />}
          disabled={!capabilities.canMoveUp}
          onPress={commands.moveUp}
        />
        <ToolbarButton
          label="Move down"
          repeats
          icon={<ArrowDown className="size-5" />}
          disabled={!capabilities.canMoveDown}
          onPress={commands.moveDown}
        />
        {capabilities.canAttachFiles ? (
          <ToolbarButton
            label="Insert image"
            icon={<ImageIcon className="size-5" />}
            // `commands` is read here, not after the picker returns: the
            // sheet takes focus from the editor, which clears the published
            // toolbar, but the command still holds its own editor.
            onPress={() =>
              void pickFiles({ accept: 'image/*', multiple: true }).then(commands.attachFiles)
            }
          />
        ) : null}
      </div>
      <div className="shrink-0 px-1">
        <ToolbarButton
          label="Hide keyboard"
          icon={<ChevronDown className="size-5" />}
          onPress={commands.dismissKeyboard}
        />
      </div>
    </div>
  )
}

/** How long a held move button waits before it starts repeating. */
const REPEAT_DELAY_MS = 500
/**
 * The pace of a held move's repeats: four steps a second, slow enough to
 * watch the block travel and lift the finger where it should land.
 */
const REPEAT_INTERVAL_MS = 250

function ToolbarButton({
  label,
  icon,
  disabled = false,
  repeats = false,
  onPress,
}: {
  label: string
  icon: ReactElement
  disabled?: boolean
  /**
   * Holding the button repeats it (the moves, as on Kore Native). Indent
   * and outdent stay one step a tap: the list commands nest without a
   * limit, so a held indent buried the row in empty lists.
   */
  repeats?: boolean
  onPress: () => void
}): ReactElement {
  const repeat = useHoldToRepeat(onPress, disabled)
  return (
    <button
      type="button"
      aria-label={label}
      disabled={disabled}
      // Focus must never leave the editor: cancelling pointerdown (and the
      // compatibility mousedown) stops the tap from moving focus, so the
      // keyboard — and with it this toolbar — can't dismiss mid-tap. The
      // dismiss button drops the keyboard explicitly via `editor.blur()`.
      onPointerDown={(event) => {
        event.preventDefault()
        if (repeats) {
          repeat.start()
        }
      }}
      onPointerUp={repeat.stop}
      onPointerCancel={repeat.stop}
      onPointerLeave={repeat.stop}
      onMouseDown={(event) => event.preventDefault()}
      onClick={() => {
        // A hold already stepped as many times as it was held.
        if (repeat.consumeClick()) {
          return
        }
        haptic('action')
        onPress()
      }}
      className="flex size-11 shrink-0 items-center justify-center rounded-md text-text-muted disabled:opacity-40"
    >
      {icon}
    </button>
  )
}

/**
 * Kore Native's held toolbar button: after a short wait the action repeats
 * until the finger lifts or the button disables (the block reached the
 * document's edge), each step with the button's tap haptic.
 */
function useHoldToRepeat(
  onPress: () => void,
  disabled: boolean,
): { start: () => void; stop: () => void; consumeClick: () => boolean } {
  const timerRef = useRef<ReturnType<typeof setTimeout> | null>(null)
  const repeatedRef = useRef(false)
  const latestRef = useRef({ onPress, disabled })
  latestRef.current = { onPress, disabled }

  const stop = (): void => {
    if (timerRef.current !== null) {
      clearTimeout(timerRef.current)
      timerRef.current = null
    }
  }

  useEffect(() => stop, [])

  const step = (): void => {
    if (latestRef.current.disabled) {
      stop()
      return
    }
    repeatedRef.current = true
    haptic('action')
    latestRef.current.onPress()
    timerRef.current = setTimeout(step, REPEAT_INTERVAL_MS)
  }

  return {
    start: () => {
      stop()
      repeatedRef.current = false
      timerRef.current = setTimeout(step, REPEAT_DELAY_MS)
    },
    stop,
    consumeClick: () => {
      const repeated = repeatedRef.current
      repeatedRef.current = false
      return repeated
    },
  }
}
