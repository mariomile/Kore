import { useCallback, useEffect, useMemo } from 'react'
import { useQueries, useQuery } from '@tanstack/react-query'
import {
  baseDisplayName,
  canvasDisplayName,
  displayNoteTitle,
  folderDisplayName,
  getNote,
  htmlDisplayName,
  htmlPageUrl,
  isHtmlPath,
  isUntitledNotePath,
  libraryFileTitle,
  listChatConversations,
  noteExists,
  openNoteTabTitle,
  paneLeaves,
  type OpenPageTab,
  type OpenTab,
  pdfDisplayName,
  tagDisplayName,
} from '@kore/core'
import { useDraftTitles } from '@/editor/draft-titles'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { htmlTitleQuery } from '@/hooks/use-html-title'
import { CHAT_QUERY_SCOPE, INDEX_QUERY_SCOPE } from '@/lib/query-client'
import { SURFACE_TAB_LABEL } from '@/providers/open-tab'
import { useGraph } from '@/providers/graph-provider'
import { useOpenTabs } from '@/providers/open-tabs-provider'

export interface OpenTabItem {
  tab: OpenTab
  title: string
  /** A split's other pages, `·`-joined, under its focused page's title. */
  subtitle?: string
}

/** The pages `tabs` show: a split stands for every page in its panes. */
function shownPages(tabs: readonly OpenTab[]): OpenPageTab[] {
  return tabs.flatMap((tab) =>
    tab.kind === 'split'
      ? paneLeaves(tab.tree).flatMap((leaf) => (leaf.page === null ? [] : [leaf.page]))
      : [tab],
  )
}

/** What a pane still to be filled is called in a split's subtitle. */
const EMPTY_PANE_TITLE = 'New pane'

/** The index rows of the notes `tabs` are titled by (note and local-graph tabs). */
function useTabNoteRows(tabs: readonly OpenTab[]) {
  const { graph } = useGraph()
  const bridgeReady = useBridgeReady()
  const titlePaths = useMemo(
    () =>
      shownPages(tabs).flatMap((tab) =>
        tab.kind === 'note' || tab.kind === 'localGraph' ? [tab.path] : [],
      ),
    [tabs],
  )
  const { data: noteRows, isSuccess: notesResolved } = useQuery({
    queryKey: [INDEX_QUERY_SCOPE, graph?.root, 'open-tab-notes', titlePaths],
    queryFn: async () => {
      const found = await Promise.all(titlePaths.map((path) => getNote(path)))
      return new Map(titlePaths.map((path, index) => [path, found[index] ?? null]))
    },
    enabled: bridgeReady && graph !== null && titlePaths.length > 0,
  })
  return { noteRows, notesResolved }
}

/**
 * Join persisted tab identities with the titles rendered by the strip and the
 * sidebar, healing tabs whose note is gone.
 */
export function useOpenTabItems(): OpenTabItem[] {
  const { tabs, activePath, pruneTab } = useOpenTabs()
  const { indexing } = useGraph()
  const items = useTabTitles(tabs)
  const { noteRows, notesResolved } = useTabNoteRows(tabs)
  // Notes shown in split panes heal too.
  const notePaths = useMemo(
    () => shownPages(tabs).flatMap((tab) => (tab.kind === 'note' ? [tab.path] : [])),
    [tabs],
  )
  // Healing: a tab whose note the index no longer knows is dropped — but
  // only once the file is gone too. The index trails the disk (watcher
  // batches), so a note born and renamed inside one batch resolves to
  // nothing for a moment while its file is right there; pruning on the
  // index alone closed exactly those tabs.
  useEffect(() => {
    if (!notesResolved || noteRows === undefined || indexing) {
      return
    }
    let cancelled = false
    for (const path of notePaths) {
      if (noteRows.get(path) !== null || path === activePath || isUntitledNotePath(path)) {
        continue
      }
      void noteExists(path).then((exists) => {
        if (!cancelled && !exists) {
          pruneTab(path)
        }
      })
    }
    return () => {
      cancelled = true
    }
  }, [notesResolved, noteRows, indexing, notePaths, activePath, pruneTab])

  return items
}

/**
 * How each of `tabs` is titled: notes through the index, conversations
 * through chat history, singleton workspace pages by their product labels.
 * The tab strip, the sidebar and the history trail all read titles here.
 */
export function useTabTitles(tabs: readonly OpenTab[]): OpenTabItem[] {
  const { graph } = useGraph()
  const bridgeReady = useBridgeReady()
  const drafts = useDraftTitles()
  const { noteRows } = useTabNoteRows(tabs)
  const pages = useMemo(() => shownPages(tabs), [tabs])
  const hasChatTabs = pages.some((tab) => tab.kind === 'chat')
  const htmlPaths = useMemo(
    () => pages.flatMap((tab) => (tab.kind === 'file' && isHtmlPath(tab.path) ? [tab.path] : [])),
    [pages],
  )
  const generation = graph?.generation ?? null
  // Read with the page screen's own query, so an open page names its tab
  // without a second read.
  const combineHtmlTitles = useCallback(
    (results: { data?: string | null | undefined }[]) =>
      new Map(htmlPaths.map((path, index) => [path, results[index]?.data])),
    [htmlPaths],
  )
  const htmlTitles = useQueries({
    queries: htmlPaths.map((path) => {
      const url = generation === null ? null : htmlPageUrl(generation, path)
      return { ...htmlTitleQuery(url ?? ''), enabled: bridgeReady && url !== null }
    }),
    combine: combineHtmlTitles,
  })

  const { data: conversations } = useQuery({
    queryKey: [CHAT_QUERY_SCOPE, 'conversations', graph?.root],
    queryFn: () => listChatConversations(),
    enabled: bridgeReady && graph !== null && hasChatTabs,
  })

  return useMemo(() => {
    const chatTitles = new Map(
      conversations?.map((conversation) => [conversation.id, conversation.title]) ?? [],
    )
    const pageTitle = (tab: OpenPageTab): string => {
      switch (tab.kind) {
        case 'note':
          return displayNoteTitle(
            openNoteTabTitle(tab.path, noteRows?.get(tab.path)?.title, drafts.get(tab.path)),
          )
        case 'chat':
          return chatTitles.get(tab.conversationId) ?? 'New chat'
        case 'base':
          return tab.path === null ? 'Bases' : baseDisplayName(tab.path)
        case 'canvas':
          return tab.path === null ? 'Canvases' : canvasDisplayName(tab.path)
        case 'localGraph':
          // Led by "Graph" so it still reads apart from the note's own tab
          // once the strip truncates it.
          return `Graph · ${displayNoteTitle(openNoteTabTitle(tab.path, noteRows?.get(tab.path)?.title, drafts.get(tab.path)))}`
        case 'file':
          return isHtmlPath(tab.path)
            ? (htmlTitles.get(tab.path) ?? htmlDisplayName(tab.path))
            : pdfDisplayName(tab.path)
        case 'library':
          return libraryFileTitle(tab.path)
        case 'surface':
          // The All Notes surface routed to a tag is that tag's own page —
          // the strip names the tag, not the generic surface.
          return tab.surface === 'allNotes' && tab.filter.kind === 'inbox'
            ? 'Inbox'
            : tab.surface === 'allNotes' && tab.filter.kind === 'tag'
              ? tagDisplayName(tab.filter.tag)
              : tab.surface === 'allNotes' && tab.filter.kind === 'folder'
                ? folderDisplayName(tab.filter.folder)
                : SURFACE_TAB_LABEL[tab.surface]
      }
    }
    return tabs.map((tab): OpenTabItem => {
      if (tab.kind !== 'split') {
        return { tab, title: pageTitle(tab) }
      }
      // A split reads as its focused page, with the others under it.
      const leaves = paneLeaves(tab.tree)
      const lead = leaves.find((leaf) => leaf.id === tab.activePane) ?? leaves[0]
      const titleOf = (page: OpenPageTab | null): string =>
        page === null ? EMPTY_PANE_TITLE : pageTitle(page)
      return {
        tab,
        title: titleOf(lead?.page ?? null),
        subtitle: leaves
          .filter((leaf) => leaf !== lead)
          .map((leaf) => titleOf(leaf.page))
          .join(' · '),
      }
    })
  }, [tabs, noteRows, conversations, drafts, htmlTitles])
}
