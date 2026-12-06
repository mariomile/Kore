import { useEffect, useMemo, useRef } from 'react'
import { definePlugin } from '@prosekit/core'
import { useExtension } from '@meowdown/react'
import { createVaultMediaPlugin } from './vault-media-plugin'

interface VaultMediaProps {
  /** The webview URL of a vault file (`resolveImageUrl` serves any file). */
  resolveUrl: (href: string) => string | null
  /** Open an embedded file whole (a PDF card's click), by its href. */
  openFile: (href: string) => void
}

/**
 * Play vault video and audio inline, and show a PDF's first page: a line
 * that is one embedded media file or PDF draws its player or page card
 * (`vault-media-plugin`). Unlike link cards nothing leaves
 * the device, so private notes get players too. Mounted as a NoteEditor
 * child.
 */
export function VaultMedia({ resolveUrl, openFile }: VaultMediaProps): null {
  const latest = useRef({ resolveUrl, openFile })
  useEffect(() => {
    latest.current = { resolveUrl, openFile }
  }, [resolveUrl, openFile])
  const extension = useMemo(
    () =>
      definePlugin(
        createVaultMediaPlugin({
          resolveUrl: (href) => latest.current.resolveUrl(href),
          openFile: (href) => {
            latest.current.openFile(href)
          },
        }),
      ),
    [],
  )
  useExtension(extension)
  return null
}
