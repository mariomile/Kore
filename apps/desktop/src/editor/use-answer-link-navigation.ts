import { use, useCallback } from 'react'
import { vaultNoteHref } from '@kore/core'
import { useMarkdownLinkNavigation } from '@/editor/use-markdown-link-navigation'
import { GraphContext } from '@/providers/graph-context'

/** `/Active/Captoo.io.md#Next` → `Captoo.io`: the note title a file link names. */
function linkedFileTitle(href: string): string {
  const path = href.split('#')[0] ?? ''
  let decoded = path
  try {
    decoded = decodeURIComponent(path)
  } catch {
    // A stray `%` keeps the authored spelling.
  }
  return (decoded.split('/').pop() ?? '').replace(/\.md$/i, '')
}

/**
 * Navigation for a Markdown note link in an agent's answer
 * (`[Captoo.io](Active/Projects/Captoo.io.md)`). An answer has no note of its
 * own, so the href reads from the vault root, and an agent's absolute path on
 * disk or `file://` URL into the vault is the same link ({@link vaultNoteHref}).
 * A path that names no note falls back to `onMissing` with the file's name,
 * so `[Plan](Plan.md)` still opens a note titled Plan elsewhere in the vault.
 */
export function useAnswerLinkNavigation(
  onMissing: (options: { target: string; openInSplit: boolean }) => void,
): (options: { href: string; openInSplit: boolean }) => void {
  // Read softly: a chat can render where no vault is open; a link then does nothing.
  const graph = use(GraphContext)?.graph ?? null
  const byTitle = useCallback(
    ({ href, openInSplit }: { href: string; openInSplit: boolean }) => {
      const target = linkedFileTitle(href)
      if (target !== '') {
        onMissing({ target, openInSplit })
      }
    },
    [onMissing],
  )
  const navigate = useMarkdownLinkNavigation(graph?.generation ?? null, '', byTitle)

  return useCallback(
    ({ href, openInSplit }: { href: string; openInSplit: boolean }) => {
      const vaultHref = graph === null ? null : vaultNoteHref(href, graph.root)
      if (vaultHref !== null) {
        navigate({ href: vaultHref, openInSplit })
      }
    },
    [graph, navigate],
  )
}
