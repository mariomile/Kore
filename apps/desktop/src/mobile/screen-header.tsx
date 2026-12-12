import type { ReactElement, ReactNode, Ref } from 'react'
import { MobileBackButton } from '@/mobile/back-button'

interface MobileScreenHeaderProps {
  title: string
  /**
   * Screen-reader name while {@link title} is empty (a note keeps its bar
   * blank until its own title scrolls away).
   */
  accessibleTitle?: string
  /** Pop the screen (the router's back, with a today fallback on cold entry). */
  onBack: () => void
  /**
   * Where the screen lives, shown in the middle while {@link title} is empty
   * (a note's folders until its own title scrolls away).
   */
  location?: ReactNode
  /** Optional trailing control (an add button, …). */
  trailing?: ReactNode
  /** A row under the bar that floats with it (a collection's view controls). */
  children?: ReactNode
  /** The measuring ref from {@link useBarHeightVar} on the screen root. */
  ref?: Ref<HTMLElement>
}

/**
 * The pushed-screen header bar: back chevron, title, optional trailing
 * control — the same chrome as the note screen, shared by the settings
 * screens so every card in the stack navigates the same way. It floats over
 * the screen as a translucent glass bar (it owns the top safe-area inset);
 * the screen pads its scroller past `--mobile-header-height`, published by
 * the `ref` the screen passes from {@link useBarHeightVar}.
 *
 * Back and the trailing control sit where the list pages (All notes, a
 * folder, a type) keep theirs: the same 16px gutter and top inset, Back
 * pulled 6px out of it and the trailing control 8px, so neither moves from
 * one screen to the next.
 */
export function MobileScreenHeader({
  title,
  accessibleTitle,
  onBack,
  trailing,
  location,
  children,
  ref,
}: MobileScreenHeaderProps): ReactElement {
  return (
    <header ref={ref} className="mobile-glass-bar mobile-bar-inset absolute inset-x-0 top-0 z-30">
      <div className="grid h-11 grid-cols-[2.75rem_minmax(0,1fr)_2.75rem] items-center px-4">
        <MobileBackButton onBack={onBack} />
        {title === '' && location !== undefined ? (
          <div className="flex min-w-0 justify-center">
            <h1 className="sr-only">{accessibleTitle}</h1>
            {location}
          </div>
        ) : (
          <h1 className="min-w-0 truncate text-center text-base font-semibold">
            {title === '' && accessibleTitle !== undefined ? (
              <span className="sr-only">{accessibleTitle}</span>
            ) : (
              title
            )}
          </h1>
        )}
        <div className="-mr-2 flex size-11 items-center justify-center justify-self-end">
          {trailing}
        </div>
      </div>
      {children === undefined ? null : <div className="px-4 pb-2">{children}</div>}
    </header>
  )
}
