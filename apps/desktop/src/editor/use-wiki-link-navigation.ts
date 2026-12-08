import { useCallback } from 'react'
import {
  errorMessage,
  noteLinkFragment,
  openAsset as openAssetCommand,
  normalizeWikiTarget,
  resolveAttachmentSource,
  resolveExistingWikiTarget,
  resolveOrCreateNoteWithTitle,
  resolveWikiTarget,
  wikiNoteReference,
  wikilinkTarget,
} from '@kore/core'
import { reportAmbiguousNoteTitle } from '@/editor/ambiguous-note-feedback'
import { revealNoteHeading } from '@/editor/editor-handle-registry'
import { useNoteLinkNavigation } from '@/hooks/use-note-link-navigation'
import { startOperation } from '@/lib/operations'
import { useLinkIntentGuard } from '@/lib/windows/use-link-intent-guard'
import { fileScreenRoute } from '@/routing/file-screen-route'
import { routeForPath, type NoteRoute } from '@/routing/route'
import { useRouter } from '@/routing/router'

function reportUnavailableNoteTitle(title: string): void {
  startOperation('Opening link').fail(
    `Couldn’t open “${title}” because a matching note is currently unavailable. Try again when it is available on this device.`,
  )
}

/**
 * Navigation for a clicked `[[wiki link]]`. Calendar-valid ISO dates preserve
 * ordinary resolution precedence, then open their lazy daily route on a miss.
 * Every other writable title goes through the ambiguity-preserving index +
 * disk resolver before it opens or creates, so an indexed duplicate cannot
 * bypass the same guard used for an index miss. With no graph generation
 * available, existing titles still use the read-only index resolver and
 * unresolved titles are a no-op.
 *
 * An `openInSplit` request (a ⌘-click or a spare-`mod` keyboard follow,
 * decided at the editor boundary from meowdown's `mod` flag) opens the
 * resolved target in the pane beside this one instead, falling back to
 * in-place navigation on surfaces without panes, so the request never makes
 * a link do nothing.
 *
 * A `#Heading` fragment (`[[Plan#Next steps]]`) scrolls the opened note to
 * that heading once its editor is on screen. A bare `[[#Next steps]]` never
 * leaves `sourcePath`: it scrolls the note it is written in, and is a no-op on
 * surfaces that pass no source note.
 *
 * Resolution is async, and the host pane can unmount or the user can act
 * again while it's in flight — a late navigate would yank the user somewhere
 * they've already left, so every navigation is gated on the shared link
 * intent ({@link useLinkIntentGuard}).
 *
 * @param generation the open graph's write generation (`GraphInfo.generation`),
 *   or `null` when no graph is writable.
 * @param sourcePath the note the links are written in, when the surface is
 *   that note's own editor.
 * @param openAttachment how a link to a vault file (`[[report.pdf]]`) opens;
 *   without one the file goes to the system's app. Either way such a link
 *   never resolves, or creates, a note named after the file.
 * @returns a stable-per-`generation` click handler for the editor's wiki-link
 *   extension.
 */
export function useWikiLinkNavigation(
  generation: number | null,
  sourcePath?: string,
  openAttachment?: (path: string) => Promise<void>,
): (options: { target: string; openInSplit: boolean }) => void {
  const navigateNoteLink = useNoteLinkNavigation()
  const beginLinkIntent = useLinkIntentGuard()
  const { navigate } = useRouter()

  return useCallback(
    ({ target: authored, openInSplit }: { target: string; openInSplit: boolean }) => {
      // The editor hands over the bracket text as written, so an Obsidian
      // alias (`[[Input/Granola/Standup|Standup]]`) must come off first:
      // otherwise the lookup misses and a new note gets the whole text.
      const target = wikilinkTarget(authored)
      const fragment = noteLinkFragment(target)
      if (wikiNoteReference(target)?.kind === 'self') {
        if (fragment !== null && sourcePath !== undefined) {
          revealNoteHeading(sourcePath, fragment)
        }
        return
      }
      const isStale = beginLinkIntent()
      const open = (route: NoteRoute, path?: string): void => {
        navigateNoteLink({ target: route, openInSplit })
        if (fragment !== null && path !== undefined) {
          revealNoteHeading(path, fragment)
        }
      }
      // A vault file never becomes a note named after it: `[[Projects.base#Table]]`,
      // `[[Map.canvas]]` and `[[report.html]]` open their own screen, any
      // other attachment (`[[report.pdf]]`) opens as a file.
      const hash = target.indexOf('#')
      const attachment = resolveAttachmentSource(
        (hash === -1 ? target : target.slice(0, hash)).trim(),
      )
      if (fileScreenRoute(target) !== null) {
        const view = hash === -1 ? '' : target.slice(hash + 1).trim()
        const route =
          attachment === null ? null : fileScreenRoute(attachment, view === '' ? null : view)
        if (route !== null) {
          navigate(route)
        }
        return
      }
      if (attachment !== null) {
        if (generation !== null) {
          const open = openAttachment ?? ((path) => openAssetCommand(path, generation))
          void open(attachment).catch((cause: unknown) => {
            startOperation('Opening attachment').fail(errorMessage(cause))
          })
        }
        return
      }
      void (async () => {
        try {
          const normalized = normalizeWikiTarget(target)
          if (normalized.raw === '') {
            return
          }
          if (normalized.date !== undefined) {
            if (generation === null) {
              const resolution = await resolveWikiTarget(normalized.raw)
              if (isStale()) {
                return
              }
              if (resolution.kind === 'resolved') {
                open(routeForPath(resolution.ref), resolution.ref)
              } else {
                open({ kind: 'daily', date: normalized.date })
              }
              return
            }

            const resolution = await resolveExistingWikiTarget(normalized.raw, generation)
            if (isStale()) {
              return
            }
            if (resolution.kind === 'resolved') {
              open(routeForPath(resolution.path), resolution.path)
            } else if (resolution.kind === 'missing') {
              open({ kind: 'daily', date: normalized.date })
            } else if (resolution.kind === 'ambiguous') {
              reportAmbiguousNoteTitle('Opening link', normalized.raw)
            } else {
              reportUnavailableNoteTitle(normalized.raw)
            }
            return
          }
          if (generation !== null) {
            const outcome = await resolveOrCreateNoteWithTitle(normalized.raw, generation)
            if (isStale()) {
              return
            }
            if (outcome.kind === 'ambiguous') {
              reportAmbiguousNoteTitle('Opening link', normalized.raw)
            } else if (outcome.kind === 'unavailable') {
              reportUnavailableNoteTitle(normalized.raw)
            } else {
              open(routeForPath(outcome.path), outcome.path)
            }
            return
          }

          const resolution = await resolveWikiTarget(normalized.raw)
          if (isStale()) {
            return
          }
          if (resolution.kind === 'resolved') {
            // Deliberately no focus request: on mobile, focusing mid-arrival
            // raises the keyboard through the stack animation. Desktop
            // autofocuses note arrivals on its own.
            open(routeForPath(resolution.ref), resolution.ref)
          }
        } catch (err) {
          console.error('wiki-link resolution failed:', err)
          startOperation('Opening link').fail(errorMessage(err))
        }
      })()
    },
    [beginLinkIntent, generation, navigate, navigateNoteLink, openAttachment, sourcePath],
  )
}
