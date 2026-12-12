import { useState, type ReactElement, type ReactNode } from 'react'
import { dailyPath } from '@kore/core'
import { Info, Note } from '@/components/icons'
import { EmptyState } from '@/components/ui/empty-state'
import { ChatContextOverview } from '@/components/chat/chat-context-overview'
import { formatMobileDayTitle } from '@/lib/dates'
import { usePeekPath } from '@/lib/selection/peek-store'
import { useSettings } from '@/providers/settings-provider'
import { useSidebar, useTabsInSidebar } from '@/providers/sidebar-provider'
import { PanelToggle } from '@/components/panel-toggle'
import { cn } from '@/lib/utils'
import type { Route } from '@/routing/route'
import { DailyContextSidebar } from './daily-context-sidebar'
import { FolderContextSidebar } from './folder-context-sidebar'
import { NoteContextSidebar } from './note-context-sidebar'
import { NotePeek } from './note-peek'
import { AskComposer, noteAskSubject, PageAskPanel, type AskSubject } from './page-ask'
import { DailyRailHeader, NoteRailHeader } from './rail-header'
import type { ContextSidebarTarget } from './sidebar-route'

interface ContextSidebarProps {
  /** The note or day the route is about, or null on routes without one. */
  target: ContextSidebarTarget | null
  /** The route beside the rail: a folder page and the chat describe themselves. */
  route: Route
}

/**
 * The right-hand rail: the inspector of the page in front of you (Mario,
 * 2026-12-10). It always describes what the focused pane shows (a note, a
 * day, a folder, the row a list points at, the chat's context) and holds
 * nothing that works the same everywhere: the Chat lives on its own page, a
 * web page opens as a pane. At its foot, "Ask about this page"
 * turns the card into a conversation focused on the page.
 */
export function ContextSidebar({ target, route }: ContextSidebarProps): ReactElement {
  const peekPath = usePeekPath()
  const { settings } = useSettings()
  const stripless = useTabsInSidebar()
  // The ask belongs to the page it was opened on: a new page shows its details.
  const subjectKey = target === null ? routeKey(route) : `${target.kind}:${pathOf(target)}`
  const [askingOn, setAskingOn] = useState<string | null>(null)
  const asking = askingOn === subjectKey

  const folder =
    route.kind === 'allNotes' && route.filter.kind === 'folder' ? route.filter.folder : null
  const subject = askSubjectFor(target, folder)

  let body: ReactNode
  if (target !== null) {
    body =
      target.kind === 'daily' ? (
        <>
          <DailyRailHeader title={formatMobileDayTitle(target.date, settings.dateFormat)} />
          <DailyContextSidebar date={target.date} />
        </>
      ) : (
        <>
          <NoteRailHeader path={target.path} />
          <NoteContextSidebar path={target.path} />
        </>
      )
  } else if (route.kind === 'chat') {
    // The chat describes its conversation: the notes it read.
    body = <ChatContextOverview />
  } else if (folder !== null) {
    body = <FolderContextSidebar folder={folder} peekPath={peekPath} />
  } else if (peekPath !== null) {
    body = <NotePeek path={peekPath} />
  } else {
    body = (
      <EmptyState
        icon={route.kind === 'allNotes' ? Note : Info}
        title={route.kind === 'allNotes' ? 'Preview' : 'Details'}
        description={
          route.kind === 'allNotes'
            ? 'Select a note to preview it here.'
            : 'Open a note to see its details here.'
        }
        className="my-auto"
      />
    )
  }

  return (
    <div className="flex h-full min-h-0 flex-col">
      {/* The rail rides the same 44px top band as the tab strip, one optical
          line across the window; on macOS the band is title-bar drag area.
          With the tabs in the sidebar there is no strip, so the band shrinks
          to the cards' 8px gutter, like the note pane's beside it. */}
      <div data-tauri-drag-region className={cn('flex-none', stripless ? 'h-2' : 'h-11')} />
      {/* The rail's own card, sunken off the window edges exactly like the
          note pane's. Its left gutter is also the resize handle's lane. */}
      <div
        data-testid="context-pane-gutter"
        className="workspace-pane-gutter min-h-0 flex-1 pl-2 pb-2"
      >
        <div
          data-corner-toggle={stripless ? '' : undefined}
          className={cn(
            'group/rail app-glass-card relative flex h-full min-h-0 flex-col overflow-hidden rounded-xl bg-surface',
            // Lifted above the overlaid title-bar strip it now reaches into.
            stripless && 'window-drag-control',
          )}
        >
          {stripless ? <ContextCornerToggle /> : null}
          {asking && subject !== null ? (
            <PageAskPanel subject={subject} onBack={() => setAskingOn(null)} />
          ) : (
            <>
              <div className="flex min-h-0 flex-1 flex-col overflow-y-auto">{body}</div>
              {subject === null ? null : (
                <AskComposer subject={subject} onAsk={() => setAskingOn(subjectKey)} />
              )}
            </>
          )}
        </div>
      </div>
    </div>
  )
}

/**
 * The tab strip's context-rail toggle, in the Details card's corner while
 * the strip is gone ("Tabs in sidebar"); the rail headers keep clear of it.
 */
function ContextCornerToggle(): ReactElement {
  const { toggleContextSidebar } = useSidebar()
  return (
    <div className="absolute top-3 right-3 z-10">
      <PanelToggle
        side="right"
        collapsed={false}
        onToggle={toggleContextSidebar}
        label="Toggle context panel"
      />
    </div>
  )
}

function pathOf(target: ContextSidebarTarget): string {
  return target.kind === 'daily' ? target.date : target.path
}

function routeKey(route: Route): string {
  return route.kind === 'allNotes' && route.filter.kind === 'folder'
    ? `folder:${route.filter.folder}`
    : route.kind
}

/** What the page's "Ask about this …" focuses on, or null where there is nothing to ask about. */
function askSubjectFor(
  target: ContextSidebarTarget | null,
  folder: string | null,
): AskSubject | null {
  if (target?.kind === 'daily') {
    return {
      noun: 'day',
      focus: [{ path: dailyPath(target.date), title: target.date }],
      instructions: '',
    }
  }
  if (target?.kind === 'note') {
    return noteAskSubject(target.path)
  }
  if (folder !== null) {
    return {
      noun: 'folder',
      focus: [],
      instructions: `The person is asking about the folder "${folder}". Search and read the notes under ${folder}/ before answering, and keep the answer about that folder.`,
    }
  }
  return null
}
