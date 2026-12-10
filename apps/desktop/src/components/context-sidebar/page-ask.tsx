import type { ReactElement } from 'react'
import { displayNoteTitle, noteFileStem, type ChatFocusNote } from '@kore/core'
import { Chat, ChevronLeft, Sparkles } from '@/components/icons'
import { ChatScreen } from '@/components/chat/chat-screen'
import { haptic } from '@/lib/haptics'
import { useOptionalChatSession } from '@/providers/chat-context'
import { useRouter } from '@/routing/router'
import { RailHeader } from './rail-header'

/** What "Ask about this page" scopes the conversation to. */
export interface AskSubject {
  /** "note", "day" or "folder": the composer reads "Ask about this note". */
  readonly noun: string
  /** Notes that ride every message, as if mentioned. */
  readonly focus: readonly ChatFocusNote[]
  /** Extra instructions for the conversation (a folder names itself here). */
  readonly instructions: string
}

/** A note's subject: the conversation rides along with the note itself. */
export function noteAskSubject(path: string): AskSubject {
  return {
    noun: 'note',
    focus: [{ path, title: displayNoteTitle(noteFileStem(path)) }],
    instructions: '',
  }
}

function sameSubject(
  subject: AskSubject,
  focus: readonly ChatFocusNote[],
  instructions: string,
): boolean {
  return (
    instructions === subject.instructions &&
    focus.length === subject.focus.length &&
    focus.every((note, index) => note.path === subject.focus[index]?.path)
  )
}

/**
 * Starts a conversation about `subject` in the shared chat session: fresh and
 * focused on it, unless the session already is. Null outside a chat session
 * (a bare host), where there is nothing to ask. Shared by the Mac Details card
 * and the iPhone "About this note" sheet.
 */
export function useStartAsk(): ((subject: AskSubject) => void) | null {
  const session = useOptionalChatSession()
  if (session === null) {
    return null
  }
  const { focusNotes, instructions, newChat, setFocusNotes, setInstructions } = session
  return (subject) => {
    if (!sameSubject(subject, focusNotes, instructions)) {
      newChat()
      setFocusNotes([...subject.focus])
      setInstructions(subject.instructions)
    }
  }
}

/**
 * The quiet field at the foot of the Details card. Pressing it turns the
 * card into a conversation about this page.
 */
export function AskComposer({
  subject,
  onAsk,
}: {
  subject: AskSubject
  onAsk: () => void
}): ReactElement | null {
  const startAsk = useStartAsk()
  if (startAsk === null) {
    return null
  }
  return (
    <div className="flex-none p-2">
      <button
        type="button"
        onClick={() => {
          haptic('snap')
          startAsk(subject)
          onAsk()
        }}
        className="flex min-h-11 w-full items-center gap-2.5 rounded-xl bg-surface-sunken px-3 text-left text-sm text-text-muted transition-colors duration-100 hover:bg-surface-hover hover:text-text-secondary"
      >
        <Sparkles aria-hidden className="size-4 shrink-0 text-accent" />
        <span className="truncate">Ask about this {subject.noun}</span>
      </button>
    </div>
  )
}

/** The card while asking: a back button to the page's details, the chat, and a way out to the Chat page. */
export function PageAskPanel({
  subject,
  onBack,
}: {
  subject: AskSubject
  onBack: () => void
}): ReactElement {
  const { navigate } = useRouter()
  return (
    <div className="flex min-h-0 flex-1 flex-col">
      <RailHeader
        icon={Sparkles}
        leading={
          <button
            type="button"
            aria-label="Back to details"
            title="Back to details"
            onClick={onBack}
            className="flex size-8 shrink-0 items-center justify-center rounded-full text-text-muted transition-colors duration-100 hover:bg-surface-hover hover:text-text"
          >
            <ChevronLeft aria-hidden className="size-4" />
          </button>
        }
        title={`Ask about this ${subject.noun}`}
        subtitle={subject.focus.length === 1 ? `Focused on ${subject.focus[0]!.title}` : null}
      >
        <button
          type="button"
          aria-label="Open in Chat"
          title="Open in Chat"
          onClick={() => navigate({ kind: 'chat' })}
          className="flex size-8 shrink-0 items-center justify-center rounded-full text-text-muted transition-colors duration-100 hover:bg-surface-hover hover:text-text"
        >
          <Chat aria-hidden className="size-4" />
        </button>
      </RailHeader>
      <div className="flex min-h-0 flex-1 flex-col">
        <ChatScreen header={false} />
      </div>
    </div>
  )
}
