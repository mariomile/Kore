import type { ReactElement, ReactNode } from 'react'
import { Check, Note, Key, Lock, Chat, Settings } from '@/components/icons'
import { Button } from '@/components/ui/button'
import { Spinner } from '@/components/ui/spinner'
import type { NativeMoveContents, NativeMovePacking } from '@/lib/native-move'

const APP_ICON = new URL('./kore-app-icon.png', import.meta.url).href

/** Where the move is: `ready` waits for the new app, `moved` is its yes. */
export type NativeMoveState = { phase: 'preparing' } | NativeMovePacking | { phase: 'moved' }

const COPY = {
  preparing: {
    title: 'Getting everything ready',
    text: 'Kore has a new iPhone app. Keep this one open for a moment while it packs your things.',
  },
  blocked: {
    title: 'Not ready to move yet',
    text: null,
  },
  ready: {
    title: 'Ready for the new Kore',
    text: 'Open the new app to bring it all in. Nothing is deleted from this one.',
  },
  moved: {
    title: 'You’re on the new Kore',
    text: 'Everything arrived, so this app has stopped syncing. You can delete it.',
  },
} satisfies Record<NativeMoveState['phase'], { title: string; text: string | null }>

interface NativeMoveScreenProps {
  state: NativeMoveState
  onOpenNative: () => void
  onRetry: () => void
  /** Back to the notes for now; the next launch offers the move again. */
  onStay: () => void
}

/** The last thing this app shows: the way to Kore's new iPhone app. */
export function NativeMoveScreen({
  state,
  onOpenNative,
  onRetry,
  onStay,
}: NativeMoveScreenProps): ReactElement {
  const { title, text } = COPY[state.phase]
  return (
    <main
      className="flex min-h-dvh w-screen flex-col bg-surface-app px-6 text-text"
      style={{
        paddingTop: 'max(env(safe-area-inset-top), 1.5rem)',
        paddingBottom: 'max(env(safe-area-inset-bottom), 1.5rem)',
      }}
    >
      <div className="mx-auto flex w-full max-w-md flex-1 flex-col">
        <div className="flex flex-1 flex-col items-center gap-8 pt-[12vh] pb-6">
          <img src={APP_ICON} alt="" className="size-28 rounded-[26px] shadow-pop" />
          <header className="space-y-2 text-center">
            <h1 className="text-[28px] font-semibold leading-tight tracking-tight text-balance">
              {title}
            </h1>
            <p className="text-[15px] leading-6 text-text-secondary text-balance">
              {state.phase === 'blocked' ? state.message : text}
            </p>
          </header>
          {state.phase === 'ready' ? <Contents contents={state.contents} /> : null}
          {state.phase === 'preparing' ? <Spinner className="size-5 text-text-muted" /> : null}
        </div>
        <footer className="flex flex-col gap-1">
          {state.phase === 'blocked' ? (
            <Button className="h-12 rounded-full text-base" onClick={onRetry}>
              Try again
            </Button>
          ) : null}
          {state.phase === 'ready' || state.phase === 'moved' ? (
            <Button className="h-12 rounded-full text-base" onClick={onOpenNative}>
              Open the new Kore
            </Button>
          ) : null}
          {state.phase === 'moved' ? null : (
            <Button
              variant="ghost"
              className="h-11 rounded-full text-text-secondary"
              onClick={onStay}
            >
              Stay here for now
            </Button>
          )}
        </footer>
      </div>
    </main>
  )
}

function Contents({ contents }: { contents: NativeMoveContents }): ReactElement {
  return (
    <ul className="w-full rounded-2xl bg-surface px-4 py-2 shadow-sm">
      {contents.notesIn === null ? null : (
        <Row icon={<Note aria-hidden />} label="Notes" value={`In ${contents.notesIn}`} />
      )}
      {contents.files > 0 ? (
        <Row
          icon={contents.notesIn === null ? <Note aria-hidden /> : <Lock aria-hidden />}
          label={contents.notesIn === null ? 'Notes and files' : 'Only on this iPhone'}
          value={contents.files.toLocaleString('en')}
        />
      ) : null}
      <Row icon={<Chat aria-hidden />} label="Chats" value={contents.chats.toLocaleString('en')} />
      <Row icon={<Settings aria-hidden />} label="Settings" />
      <Row icon={<Key aria-hidden />} label="Keys and sign-ins" />
    </ul>
  )
}

function Row({
  icon,
  label,
  value,
}: {
  icon: ReactNode
  label: string
  value?: string
}): ReactElement {
  return (
    <li className="flex h-11 items-center gap-3 text-[15px] [&_svg]:size-5">
      <span className="text-text-secondary">{icon}</span>
      <span className="flex-1 truncate">{label}</span>
      <span className="text-sm tabular-nums text-text-muted">
        {value ?? <Check aria-label="Ready" className="text-success" />}
      </span>
    </li>
  )
}
