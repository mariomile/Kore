import { useEffect, useMemo, useState, type ReactElement } from 'react'
import { getVirtualElementFromRange, type EditorExtension } from '@meowdown/core'
import { useEditor } from '@meowdown/react'
import { Link, Sparkles } from '@/components/icons'
import { Button } from '@/components/ui/button'
import { Popover, PopoverContent } from '@/components/ui/popover'
import { cn } from '@/lib/utils'
import type { SelectionLinkRange } from './link-selection'

/**
 * Mac: the round pill under a text selection (Craft's selection bar, in the
 * block toolbar's shape). It replaces meowdown's lone AI button, so linking
 * and AI share one place. Shown a beat after the selection settles, like the
 * button it replaces, so a drag-select does not flicker it.
 */
export function SelectionBubble({
  range,
  aiEnabled,
  onLink,
  onOpenAi,
}: {
  range: SelectionLinkRange
  aiEnabled: boolean
  onLink: () => void
  onOpenAi: () => void
}): ReactElement | null {
  const editor = useEditor<EditorExtension>()
  // Keyed by the range, so a new selection remounts this and waits again.
  const [visible, setVisible] = useState(false)
  useEffect(() => {
    const timer = setTimeout(() => setVisible(true), 250)
    return () => clearTimeout(timer)
  }, [])
  const anchor = useMemo(
    () => getVirtualElementFromRange(editor.view, { from: range.to, to: range.to }),
    [editor, range.to],
  )
  if (!visible) {
    return null
  }
  return (
    <Popover open onOpenChange={() => {}}>
      <PopoverContent
        anchor={anchor}
        side="bottom"
        sideOffset={6}
        initialFocus={false}
        finalFocus={false}
        data-testid="selection-bubble"
        className={cn(
          'w-auto flex-row gap-0.5 rounded-full border border-border bg-popover p-1 shadow-pop ring-0',
        )}
      >
        <Button
          type="button"
          variant="ghost"
          size="icon-sm"
          aria-label="Link"
          title="Link (⌘K)"
          onPointerDown={(event) => event.preventDefault()}
          onClick={onLink}
        >
          <Link aria-hidden className="size-4" />
        </Button>
        {aiEnabled ? (
          <Button
            type="button"
            variant="ghost"
            size="icon-sm"
            aria-label="Ask AI"
            title="Ask AI (⌘⇧J)"
            onPointerDown={(event) => event.preventDefault()}
            onClick={onOpenAi}
          >
            <Sparkles aria-hidden className="size-4 text-accent" />
          </Button>
        ) : null}
      </PopoverContent>
    </Popover>
  )
}
