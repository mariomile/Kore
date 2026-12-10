import { useEffect, useState, type ReactElement } from 'react'
import type { EditorExtension } from '@meowdown/core'
import { useEditor } from '@meowdown/react'
import { knownLinkPreview, LINK_LOOKS, type LinkLook } from '@kore/core'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuLabel,
  DropdownMenuRadioGroup,
  DropdownMenuRadioItem,
} from '@/components/ui/dropdown-menu'
import { LINK_LAYOUT_EVENT } from './link-card-dom'
import { applyLinkLook, linkElementAt, linkSiteAt, type LinkSite } from './link-layout'
import { whenEditorMounted } from './when-editor-mounted'

interface OpenMenu {
  /** Where the link was when the menu opened: choosing can redraw it. */
  readonly anchor: { getBoundingClientRect: () => DOMRect }
  readonly site: LinkSite
}

const LABELS: Readonly<Record<LinkLook, string>> = {
  mention: 'Mention',
  card: 'Card',
  preview: 'Preview',
  plain: 'Plain link',
}

/** Each look drawn as its own shape: a pill, a card, a filled preview, a rule. */
function LookGlyph({ look }: { look: LinkLook }): ReactElement {
  return (
    <svg
      viewBox="0 0 30 20"
      aria-hidden
      className="h-4 w-6 shrink-0 text-text-muted"
      fill={look === 'preview' ? 'currentColor' : 'none'}
      fillOpacity={look === 'preview' ? 0.35 : undefined}
      stroke="currentColor"
      strokeLinecap="round"
      strokeWidth={1.5}
    >
      {look === 'mention' ? <rect x="1.5" y="6" width="27" height="8" rx="4" /> : null}
      {look === 'card' || look === 'preview' ? (
        <rect x="2.5" y="2.5" width="25" height="15" rx="4" />
      ) : null}
      {look === 'plain' ? <path d="M4 14h22" /> : null}
    </svg>
  )
}

/** The page's title for a Mention, from the link's own words or its preview. */
function mentionTitle(site: LinkSite): string | null {
  if (site.title !== null) {
    return site.title
  }
  const preview = knownLinkPreview(site.url)
  return preview?.kind === 'page' ? preview.title : null
}

/**
 * "Show link as": Mention, Card, Preview, Plain link. Opened on a link
 * wherever it is drawn: by a card's appearance button
 * ({@link LINK_LAYOUT_EVENT}), a right-click on Mac, or a hold on iPhone
 * (`block-swipe` turns a hold that starts on a link into the same event).
 * Choosing rewrites the link's Markdown (`link-layout`). Mounted as a
 * NoteEditor child.
 */
export function LinkLayoutMenu(): ReactElement {
  const editor = useEditor<EditorExtension>()
  const [menu, setMenu] = useState<OpenMenu | null>(null)

  useEffect(() => {
    let detach: (() => void) | null = null
    const cancelMount = whenEditorMounted(editor, () => {
      const root = editor.view.dom
      const open = (target: EventTarget | null): boolean => {
        if (!(target instanceof Element)) {
          return false
        }
        const site = linkSiteAt(editor.view, target)
        if (site === null) {
          return false
        }
        const rect = (linkElementAt(target) ?? target).getBoundingClientRect()
        setMenu({ anchor: { getBoundingClientRect: () => rect }, site })
        return true
      }
      const onRequest = (event: Event) => {
        open(event.target)
      }
      const onContextMenu = (event: MouseEvent) => {
        if (open(event.target)) {
          event.preventDefault()
        }
      }
      root.addEventListener(LINK_LAYOUT_EVENT, onRequest)
      root.addEventListener('contextmenu', onContextMenu)
      detach = () => {
        root.removeEventListener(LINK_LAYOUT_EVENT, onRequest)
        root.removeEventListener('contextmenu', onContextMenu)
      }
    })
    return () => {
      cancelMount()
      detach?.()
    }
  }, [editor])

  const choose = (look: LinkLook) => {
    if (menu === null || !editor.mounted) {
      return
    }
    setMenu(null)
    if (look !== menu.site.look) {
      applyLinkLook(
        editor.view,
        (markdown) => editor.commands.insertMarkdown(markdown),
        menu.site,
        look,
        mentionTitle(menu.site),
      )
    }
  }

  return (
    <DropdownMenu
      open={menu !== null}
      onOpenChange={(open) => {
        if (!open) setMenu(null)
      }}
    >
      {menu !== null ? (
        <DropdownMenuContent
          align="start"
          anchor={menu.anchor}
          className="w-52 min-w-52"
          data-testid="link-layout-menu"
          side="bottom"
          sideOffset={6}
        >
          <DropdownMenuRadioGroup
            value={menu.site.look}
            onValueChange={(value) => {
              const look = LINK_LOOKS.find((candidate) => candidate === value)
              if (look !== undefined) choose(look)
            }}
          >
            <DropdownMenuLabel>Show link as</DropdownMenuLabel>
            {LINK_LOOKS.map((look) => (
              <DropdownMenuRadioItem
                key={look}
                value={look}
                disabled={(look === 'card' || look === 'preview') && !menu.site.canBlock}
                className="gap-2.5 py-1.5"
              >
                <LookGlyph look={look} />
                {LABELS[look]}
              </DropdownMenuRadioItem>
            ))}
          </DropdownMenuRadioGroup>
        </DropdownMenuContent>
      ) : null}
    </DropdownMenu>
  )
}
