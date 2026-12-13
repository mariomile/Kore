import { useEffect, type ReactElement } from 'react'
import { SidebarSection } from '@/components/context-sidebar/sidebar-section'
import { useCloudNoteVersions } from '@/lib/cloud/cloud-versions'
import { previewAt, setVersionPreview, useVersionPreview } from '@/lib/cloud/version-preview-store'
import { useSettings } from '@/providers/settings-provider'
import { VERSIONS_PROMISE, VersionsList } from './versions-list'

/**
 * The Mac rail's Versions (Kore Cloud on): every kept text of the open note
 * by day, the current one on top. Picking one shows it in the note's pane,
 * with what it changed and Restore; picking the current one goes back.
 */
export function CloudVersionsSection({ path }: { path: string }): ReactElement {
  const { settings } = useSettings()
  const { versions, pending, failed } = useCloudNoteVersions(path)
  const preview = useVersionPreview(path)
  const selected =
    preview === null
      ? 0
      : Math.max(
          0,
          versions.findIndex((version) => version.id === preview.version.id),
        )

  // Leaving the note (or closing the rail) ends the look at an earlier version.
  useEffect(
    () => () => {
      setVersionPreview(null)
    },
    [path],
  )

  return (
    <SidebarSection storageKey="note-history" title="Versions">
      {versions.length === 0 ? (
        <p className="px-3 text-xs text-text-muted">
          {failed
            ? 'Kore Cloud didn’t answer. Versions show up again once it does.'
            : pending
              ? 'Loading versions…'
              : 'No versions yet.'}
        </p>
      ) : (
        <div className="flex flex-col gap-4">
          <VersionsList
            versions={versions}
            selected={selected}
            prefs={settings}
            onSelect={(index) => setVersionPreview(previewAt(path, versions, index))}
          />
          <p className="px-3 text-2xs leading-4 text-text-muted">{VERSIONS_PROMISE}</p>
        </div>
      )}
    </SidebarSection>
  )
}
