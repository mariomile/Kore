import { useState, type FormEvent, type ReactElement } from 'react'
import { errorMessage } from '@kore/core'
import { FolderCommandList } from '@/components/folders/folder-command-list'
import { ChevronDown, Folder } from '@/components/icons'
import { Button } from '@/components/ui/button'
import {
  Dialog,
  DialogClose,
  DialogContent,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from '@/components/ui/dialog'
import { Input } from '@/components/ui/input'
import { Popover, PopoverContent, PopoverTrigger } from '@/components/ui/popover'
import { useFolderChoices } from '@/lib/folders/use-folder-choices'
import { useRouter } from '@/routing/router'
import { useCreateCanvas } from './use-canvas'

interface NewCanvasDialogProps {
  /** Where the folder field starts: the newest canvas's folder, or `''` (the vault root). */
  suggestedFolder: string
  onClose: () => void
}

/**
 * New canvas: a name and the folder to save it in (the same searchable
 * folder tree as Move to…), then an empty board opens. The file is plain
 * JSON Canvas, so Obsidian opens it too.
 */
export function NewCanvasDialog({ suggestedFolder, onClose }: NewCanvasDialogProps): ReactElement {
  const create = useCreateCanvas()
  const { navigate } = useRouter()
  const [name, setName] = useState('Untitled canvas')
  const [folder, setFolder] = useState(suggestedFolder)
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)

  const submit = async (event: FormEvent): Promise<void> => {
    event.preventDefault()
    if (busy || create === null || name.trim() === '') {
      return
    }
    setBusy(true)
    setError(null)
    try {
      const path = await create(folder, name)
      onClose()
      navigate({ kind: 'canvas', path })
    } catch (cause) {
      setError(errorMessage(cause))
      setBusy(false)
    }
  }

  return (
    <Dialog open onOpenChange={(open) => !open && onClose()}>
      <DialogContent className="max-w-sm">
        <DialogHeader>
          <DialogTitle>New canvas</DialogTitle>
        </DialogHeader>
        <form onSubmit={(event) => void submit(event)} className="flex flex-col gap-3">
          <Input
            autoFocus
            onFocus={(event) => event.currentTarget.select()}
            aria-label="Canvas name"
            placeholder="Canvas name"
            value={name}
            disabled={busy}
            onChange={(event) => {
              setName(event.target.value)
              setError(null)
            }}
          />
          <div className="flex items-center gap-2 text-[13px] text-text-muted">
            <span className="flex-none">Save in</span>
            <FolderField folder={folder} onChange={setFolder} />
          </div>
          {error !== null ? (
            <p role="alert" className="text-xs text-danger">
              {error}
            </p>
          ) : null}
          <DialogFooter>
            <DialogClose render={<Button type="button" variant="ghost" disabled={busy} />}>
              Cancel
            </DialogClose>
            <Button type="submit" disabled={name.trim() === '' || busy || create === null}>
              {busy ? 'Creating…' : 'Create'}
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  )
}

function FolderField({
  folder,
  onChange,
}: {
  folder: string
  onChange: (folder: string) => void
}): ReactElement {
  const [open, setOpen] = useState(false)
  const choose = (next: string): void => {
    setOpen(false)
    onChange(next)
  }
  return (
    <Popover open={open} onOpenChange={setOpen}>
      <PopoverTrigger
        aria-label="Folder to save in"
        title={folder === '' ? undefined : folder}
        className="flex h-8 min-w-0 items-center gap-1.5 rounded-full bg-surface-hover pr-2 pl-2.5 text-[13px] text-text transition-colors duration-150 ease-swift outline-none hover:bg-surface-active focus-visible:ring-2 focus-visible:ring-ring data-popup-open:bg-surface-active"
      >
        <Folder aria-hidden className="size-3.5 flex-none text-text-muted" />
        <span className="min-w-0 truncate">
          {folder === '' ? 'Vault root' : folder.replaceAll('/', ' › ')}
        </span>
        <ChevronDown aria-hidden className="size-3.5 flex-none text-text-muted" />
      </PopoverTrigger>
      <PopoverContent
        align="start"
        className="w-80 p-0 **:data-[slot=command-list]:h-80 **:data-[slot=command-list]:max-h-80"
      >
        {open ? <FolderList folder={folder} onChoose={choose} /> : null}
      </PopoverContent>
    </Popover>
  )
}

/** Mounted only while the popover is open: it reads the whole folder tree. */
function FolderList({
  folder,
  onChoose,
}: {
  folder: string
  onChoose: (folder: string) => void
}): ReactElement {
  const choices = useFolderChoices({ reveal: folder === '' ? null : folder })
  return (
    <FolderCommandList
      choices={choices}
      label="Folder to save in"
      placeholder="Find or create a folder…"
      current={folder === '' ? null : folder}
      first={{ name: 'Vault root', checked: folder === '', onChoose: () => onChoose('') }}
      suggestions={[]}
      onChoose={onChoose}
    />
  )
}
