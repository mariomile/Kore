import { useEffect, useMemo, useState, type ReactElement } from 'react'
import {
  errorMessage,
  restoreReason,
  splitFrontmatter,
  versionDiffMarkdown,
  versionWriterLabel,
} from '@kore/core'
import { Restart } from '@/components/icons'
import { NoteFolderBreadcrumb } from '@/components/note-folder-breadcrumb'
import { MarkdownPreview } from '@/editor/markdown-preview'
import { useCloudRestore } from '@/lib/cloud/cloud-versions'
import { setVersionPreview, type VersionPreview } from '@/lib/cloud/version-preview-store'
import { cn } from '@/lib/utils'
import { useSettings } from '@/providers/settings-provider'
import { versionMoment } from './versions-list'

/**
 * An earlier version of a note, in the note's own pane (Mario, 2026-12-13):
 * its text as the page would show it, with what it changed against the
 * version before it (added words highlighted, removed ones struck), under a
 * floating pill that names it and offers Back to current and Restore. On the
 * iPhone that pill is a card at the bottom, under the thumb. Read-only:
 * restoring writes it back as a new version, so the text it replaces stays
 * in the history too.
 */
export function NoteVersionView({
  preview,
  touch,
  gutterClassName,
}: {
  preview: VersionPreview
  /** iPhone: the pill becomes a card at the bottom, sized for the thumb. */
  touch: boolean
  gutterClassName?: string | undefined
}): ReactElement {
  const { settings } = useSettings()
  const { restoreVersion } = useCloudRestore()
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const { path, version, previous } = preview

  const body = useMemo(
    () =>
      versionDiffMarkdown(
        previous === null ? null : splitFrontmatter(previous).body,
        splitFrontmatter(version.source).body,
      ),
    [previous, version.source],
  )

  const back = (): void => setVersionPreview(null)
  const restore = async (): Promise<void> => {
    setBusy(true)
    setError(null)
    try {
      await restoreVersion(path, version.source, restoreReason(version))
      setVersionPreview(null)
    } catch (caught: unknown) {
      setError(errorMessage(caught))
      setBusy(false)
    }
  }

  useEffect(() => {
    const onKey = (event: KeyboardEvent): void => {
      if (event.key === 'Escape') {
        setVersionPreview(null)
      }
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [])

  const moment = versionMoment(version, settings)
  const writer = versionWriterLabel(version.writer)
  const label = (className: string): ReactElement => (
    <span className={cn('text-sm text-text-muted', className)}>
      Version of <span className="font-medium text-text">{moment}</span> · {writer}
    </span>
  )
  const actions = (
    <>
      <button
        type="button"
        onClick={back}
        className={cn(
          'rounded-full bg-surface-hover font-medium text-text transition-colors duration-150 ease-swift hover:bg-surface-active',
          touch ? 'h-11 flex-1 text-base' : 'h-8 px-3.5 text-sm',
        )}
      >
        Back to current
      </button>
      <button
        type="button"
        disabled={busy}
        onClick={() => void restore()}
        className={cn(
          'flex items-center justify-center gap-1.5 rounded-full bg-accent-fill font-medium text-text-on-brand transition-opacity duration-150 ease-swift hover:opacity-90 disabled:opacity-60',
          touch ? 'h-11 flex-1 text-base' : 'h-8 px-3.5 text-sm',
        )}
      >
        <Restart aria-hidden className={touch ? 'size-5' : 'size-4'} />
        {busy ? 'Restoring…' : 'Restore'}
      </button>
    </>
  )

  return (
    <div className="kore-version-view relative" aria-label={`Version of ${moment} by ${writer}`}>
      {touch ? null : (
        <div className="pointer-events-none sticky top-3 z-20 flex justify-center">
          <div
            role="toolbar"
            aria-label="Earlier version"
            className="pointer-events-auto flex items-center gap-1 rounded-full bg-surface/90 p-1 shadow-lg ring-1 ring-border backdrop-blur"
          >
            {label('px-3')}
            {actions}
          </div>
        </div>
      )}
      <div className={cn(touch ? 'pb-36' : 'pt-6', gutterClassName)}>
        {error === null ? null : (
          <p role="alert" className="mb-4 text-sm text-destructive">
            Couldn’t restore this version: {error}
          </p>
        )}
        {touch ? null : <NoteFolderBreadcrumb path={path} className="mb-3" />}
        <MarkdownPreview
          content={body}
          interactive={false}
          dateFormat={settings.dateFormat}
          className="kore-note-surface kore-version-diff"
        />
      </div>
      {touch ? (
        <div
          role="toolbar"
          aria-label="Earlier version"
          className="fixed inset-x-3 z-30 flex flex-col gap-2 rounded-3xl bg-surface/90 p-2 pt-3 shadow-lg ring-1 ring-border backdrop-blur"
          style={{
            bottom: 'calc(var(--mobile-tab-bar-height, env(safe-area-inset-bottom)) + 0.5rem)',
          }}
        >
          {label('text-center')}
          <div className="flex gap-2">{actions}</div>
        </div>
      ) : null}
    </div>
  )
}
