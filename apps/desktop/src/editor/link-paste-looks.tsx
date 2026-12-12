import { useMemo } from 'react'
import type { EditorExtension } from '@meowdown/core'
import { useEditor, useExtension } from '@meowdown/react'
import { definePlugin } from '@prosekit/core'
import { knownLinkPreview, pastedLinkLook, type LinkLook } from '@kore/core'
import { closeHistory } from '@prosekit/pm/history'
import { Plugin, PluginKey } from '@prosekit/pm/state'
import type { EditorView } from '@prosekit/pm/view'
import { useSettings } from '@/providers/settings-provider'
import { applyLinkLook } from './link-layout'
import { isWebUrl } from './open-external-link'

/**
 * The web address a paste holds and nothing else, or null. A paste of files
 * (an image with its URL as text) is not a link paste.
 */
function pastedUrl(event: ClipboardEvent): string | null {
  const data = event.clipboardData
  if (data === null || data.files.length > 0) {
    return null
  }
  const text = data.getData('text/plain').trim()
  return text !== '' && !/\s/.test(text) && isWebUrl(text) ? text : null
}

/**
 * Write `url`, pasted on the empty line under the caret, as `look`. The bare
 * address lands first as its own undo step, so one Undo turns a Preview
 * back into the address. Returns false (paste as usual) anywhere but an
 * empty paragraph.
 */
export function pasteLinkAs(
  view: EditorView,
  insertMarkdown: (markdown: string) => void,
  url: string,
  look: LinkLook,
): boolean {
  const { selection } = view.state
  const line = selection.$from.parent
  if (!selection.empty || line.type.name !== 'paragraph' || line.content.size > 0) {
    return false
  }
  const from = selection.from
  view.dispatch(closeHistory(view.state.tr.insertText(url, from)))
  if (look === 'card') {
    return true
  }
  // Seal the address as its own undo step before the look rewrites it.
  view.dispatch(closeHistory(view.state.tr))
  const preview = knownLinkPreview(url)
  applyLinkLook(
    view,
    insertMarkdown,
    {
      url,
      title: null,
      look: 'card',
      source: { kind: 'text', from, to: from + url.length },
      canBlock: true,
    },
    look,
    preview?.kind === 'page' ? preview.title : null,
  )
  return true
}

const linkPasteKey = new PluginKey('kore-link-paste-looks')

/**
 * A web address pasted alone on an empty line takes its site's look from
 * Settings, Writing, Links: YouTube and X as the real thing, other pages as
 * a card, unless changed there. Pasting over words still links them, and a
 * paste anywhere else is a plain paste. Mounted as a NoteEditor child.
 */
export function LinkPasteLooks(): null {
  const editor = useEditor<EditorExtension>()
  const { settings } = useSettings()
  const { pasteLinkLookYouTube, pasteLinkLookX, pasteLinkLookOther } = settings
  useExtension(
    useMemo(() => {
      const looks = { pasteLinkLookYouTube, pasteLinkLookX, pasteLinkLookOther }
      return definePlugin(
        new Plugin({
          key: linkPasteKey,
          props: {
            handlePaste: (view, event) => {
              const url = pastedUrl(event)
              return (
                url !== null &&
                pasteLinkAs(
                  view,
                  (markdown) => editor.commands.insertMarkdown(markdown),
                  url,
                  pastedLinkLook(looks, url),
                )
              )
            },
          },
        }),
      )
    }, [editor, pasteLinkLookYouTube, pasteLinkLookX, pasteLinkLookOther]),
  )
  return null
}
