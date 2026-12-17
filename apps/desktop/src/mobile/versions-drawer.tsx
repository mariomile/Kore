import type { ReactElement } from 'react'
import { VERSIONS_PROMISE, VersionsList } from '@/components/versions/versions-list'
import { Drawer, DrawerBody, DrawerContent, DrawerTitle } from '@/components/ui/drawer'
import { Spinner } from '@/components/ui/spinner'
import { useCloudNoteVersions } from '@/lib/cloud/cloud-versions'
import { previewAt, setVersionPreview } from '@/lib/cloud/version-preview-store'
import { haptic } from '@/lib/haptics'
import { useSettings } from '@/providers/settings-provider'

/**
 * The iPhone's Versions for one note, from the note's "⋯" sheet: the same
 * list as the Mac's rail, sized for the thumb. A version opens in the note
 * screen itself, with Back to current and Restore under the thumb.
 */
export function VersionsDrawer({
  path,
  onClose,
}: {
  path: string
  onClose: () => void
}): ReactElement {
  const { settings } = useSettings()
  const { versions, pending, failed } = useCloudNoteVersions(path)

  return (
    <Drawer
      open
      onOpenChange={(open) => {
        if (!open) onClose()
      }}
    >
      <DrawerContent>
        <DrawerTitle className="px-5 pt-2 text-lg font-semibold">Versions</DrawerTitle>
        <DrawerBody className="flex flex-col gap-4 px-2 pt-3 pb-6">
          {versions.length === 0 ? (
            pending ? (
              <div className="flex justify-center py-10">
                <Spinner />
              </div>
            ) : (
              <p className="px-3 text-base text-text-muted">
                {failed ? 'Kore Cloud didn’t answer. Try again in a moment.' : 'No versions yet.'}
              </p>
            )
          ) : (
            <>
              <VersionsList
                versions={versions}
                selected={0}
                prefs={settings}
                size="sheet"
                onSelect={(index) => {
                  haptic('selection')
                  setVersionPreview(previewAt(path, versions, index))
                  onClose()
                }}
              />
              <p className="px-3 text-sm text-text-muted">{VERSIONS_PROMISE}</p>
            </>
          )}
        </DrawerBody>
      </DrawerContent>
    </Drawer>
  )
}
