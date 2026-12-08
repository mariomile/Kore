import { useState, type ReactElement } from 'react'
import { isFolderNoteHome, typeHomeFolder, withTypeHomeFolder } from '@kore/core'
import { ChevronDown, ChevronRight, Folder } from '@/components/icons'
import { FolderCommandList } from '@/components/folders/folder-command-list'
import { Popover, PopoverContent, PopoverTrigger } from '@/components/ui/popover'
import { folderOption } from '@/lib/folders/folder-options'
import { TagSettingRow } from './tag-setting-row'
import { useTypeFolderChoices } from './use-type-folder-choices'

interface TagFolderFieldProps {
  /** The tag being configured: its notes' folders are suggested first. */
  tag: string
  /** The type's `folder:` as stored (may end in `/{title}`), or null. */
  folder: string | null
  onChange: (folder: string | null) => void
  /** The phone sheet: the row opens the Folder page instead of a popover. */
  onOpenPage?: () => void
}

/**
 * The type's home folder (`folder:` on the definition): new notes of the
 * type are born there, from any surface (a table row, a relation, the CLI,
 * an agent). Existing notes never move. On the Mac the row's pill opens a
 * searchable folder tree; on the iPhone the row opens {@link TagFolderPage}.
 * A `/{title}` suffix written in the tag file (each note in its own folder)
 * is kept as stored, not offered here.
 */
export function TagFolderField({
  tag,
  folder,
  onChange,
  onOpenPage,
}: TagFolderFieldProps): ReactElement {
  const base = folder === null ? null : typeHomeFolder(folder)
  const description = folderDescription(base, folder !== null && isFolderNoteHome(folder))
  const name = base === null ? 'Default folder' : folderOption(base).name
  if (onOpenPage !== undefined) {
    return (
      <TagSettingRow
        icon={Folder}
        title="Folder"
        description={description}
        touch
        onPress={onOpenPage}
      >
        <span className="flex max-w-40 items-center gap-1 text-base text-text-muted">
          <span className="truncate">{name}</span>
          <ChevronRight aria-hidden className="size-4 shrink-0" />
        </span>
      </TagSettingRow>
    )
  }
  return (
    <TagSettingRow icon={Folder} title="Folder" description={description}>
      <FolderPopover tag={tag} folder={folder} base={base} name={name} onChange={onChange} />
    </TagSettingRow>
  )
}

function FolderPopover({
  tag,
  folder,
  base,
  name,
  onChange,
}: {
  tag: string
  folder: string | null
  base: string | null
  name: string
  onChange: (folder: string | null) => void
}): ReactElement {
  const [open, setOpen] = useState(false)
  const choose = (next: string | null): void => {
    setOpen(false)
    onChange(withTypeHomeFolder(folder, next))
  }
  return (
    <Popover open={open} onOpenChange={setOpen}>
      <PopoverTrigger
        aria-label="Folder for new notes"
        title={base ?? undefined}
        className="flex h-8 max-w-52 min-w-32 items-center justify-between gap-1.5 rounded-lg border border-input py-2 pr-2 pl-2.5 text-sm transition-colors outline-none hover:bg-surface-hover focus-visible:ring-2 focus-visible:ring-ring data-popup-open:bg-surface-hover dark:bg-input/30 dark:hover:bg-input/50"
      >
        <span className="truncate">{name}</span>
        <ChevronDown aria-hidden className="size-4 shrink-0 text-text-muted" />
      </PopoverTrigger>
      <PopoverContent
        align="end"
        className="w-80 p-0 **:data-[slot=command-list]:h-80 **:data-[slot=command-list]:max-h-80"
      >
        {open ? <TypeFolderCommandList tag={tag} base={base} onChoose={choose} /> : null}
      </PopoverContent>
    </Popover>
  )
}

/** Mounted only while the popover is open: it reads the whole folder tree. */
function TypeFolderCommandList({
  tag,
  base,
  onChoose,
}: {
  tag: string
  base: string | null
  onChoose: (folder: string | null) => void
}): ReactElement {
  const choices = useTypeFolderChoices(tag, base)
  return (
    <FolderCommandList
      choices={choices}
      label="Folder for new notes"
      placeholder="Find or create a folder…"
      current={base}
      first={{
        name: 'Default folder',
        detail: choices.defaultDetail,
        checked: base === null,
        onChoose: () => onChoose(null),
      }}
      suggestions={choices.suggestions}
      onChoose={onChoose}
    />
  )
}

function folderDescription(base: string | null, perNote: boolean): string {
  if (base === null) {
    return 'Where new notes go'
  }
  return perNote
    ? 'New notes go here, each in its own folder'
    : 'New notes go here. Existing ones stay put.'
}
