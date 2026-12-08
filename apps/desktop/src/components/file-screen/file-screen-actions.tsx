import type { ReactElement } from 'react'
import { ExternalLink, Share } from '@/components/icons'
import { Button } from '@/components/ui/button'
import { useAssetPersistence } from '@/editor/use-asset-persistence'
import { useShareableFile } from './use-shareable-file'

/** A header pill on a vault file's page (Mac). */
export const FILE_PILL_CLASS =
  'flex h-7 items-center gap-1.5 rounded-full bg-surface-hover px-3 text-[13px] font-medium text-text-secondary transition-colors hover:text-text disabled:opacity-50 [&_svg]:size-3.5 [&_svg]:text-text-muted'

/** Hand the file to the system's app for it (a browser, Preview). */
export function OpenExternallyButton({
  path,
  generation,
  label,
}: {
  path: string
  generation: number | null
  label: string
}): ReactElement {
  const { openAsset } = useAssetPersistence(generation)
  return (
    <button
      type="button"
      onClick={() => {
        void openAsset(path)
      }}
      className={FILE_PILL_CLASS}
    >
      <ExternalLink aria-hidden />
      {label}
    </button>
  )
}

/** The share sheet, from an iPhone header's trailing slot: a round icon button. */
export function ShareFileButton({
  url,
  fileName,
  type,
}: {
  url: string | null
  fileName: string
  type: string
}): ReactElement {
  const file = useShareableFile(url, fileName, type)
  return (
    <Button
      variant="ghost"
      size="icon"
      className="size-11 rounded-full"
      aria-label="Share"
      disabled={file === null}
      onClick={() => {
        if (file !== null) {
          void navigator.share({ files: [file], title: fileName }).catch(() => undefined)
        }
      }}
    >
      <Share />
    </Button>
  )
}
