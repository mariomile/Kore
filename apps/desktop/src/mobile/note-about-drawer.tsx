import type { ReactElement } from 'react'
import { AgentsSection } from '@/components/context-sidebar/agents-section'
import { DecisionSection } from '@/components/context-sidebar/decision-section'
import { NoteTasksSection } from '@/components/context-sidebar/note-tasks-section'
import { noteAskSubject, useStartAsk } from '@/components/context-sidebar/page-ask'
import { NoteRailHeader } from '@/components/context-sidebar/rail-header'
import { Sparkles } from '@/components/icons'
import { Drawer, DrawerBody, DrawerContent, DrawerTitle } from '@/components/ui/drawer'
import { haptic } from '@/lib/haptics'
import { useRouter } from '@/routing/router'

/**
 * The iPhone's Details for one note, opened from the note's "⋯" sheet: the
 * same inspector as the Mac's right rail (what the note is, its open tasks,
 * its latest decision, the agents that touched it) and "Ask about this note",
 * which opens Chat focused on it. Each section hides itself when empty.
 */
export function NoteAboutDrawer({
  path,
  onClose,
}: {
  path: string
  onClose: () => void
}): ReactElement {
  const startAsk = useStartAsk()
  const { navigate } = useRouter()

  return (
    <Drawer
      open
      onOpenChange={(open) => {
        if (!open) onClose()
      }}
    >
      <DrawerContent>
        <DrawerTitle className="sr-only">About this note</DrawerTitle>
        <DrawerBody className="flex flex-col gap-4 px-2 pt-2 pb-6">
          <NoteRailHeader path={path} />
          <NoteTasksSection path={path} />
          <DecisionSection path={path} />
          <AgentsSection scope={{ kind: 'note', path }} />
          {startAsk === null ? null : (
            <button
              type="button"
              onClick={() => {
                haptic('snap')
                startAsk(noteAskSubject(path))
                onClose()
                navigate({ kind: 'chat' })
              }}
              className="mx-2 flex min-h-12 items-center gap-3 rounded-xl bg-surface-sunken px-4 text-left text-base text-text-muted transition-transform duration-150 ease-swift active:scale-[0.98] motion-reduce:transition-none"
            >
              <Sparkles aria-hidden className="size-5 shrink-0 text-accent" />
              Ask about this note
            </button>
          )}
        </DrawerBody>
      </DrawerContent>
    </Drawer>
  )
}
