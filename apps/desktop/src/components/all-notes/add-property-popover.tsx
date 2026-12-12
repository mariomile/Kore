import { useState, type FormEvent, type ReactElement, type ReactNode } from 'react'
import { tagPropertyTypeSchema, type TagPropertyType } from '@kore/core'
import { PROPERTY_TYPE_LABELS } from '@/components/tags/tag-config-drafts'
import { Input } from '@/components/ui/input'
import { Popover, PopoverContent, PopoverTrigger } from '@/components/ui/popover'
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from '@/components/ui/select'

/** Append a property to the tag's schema; rejects with a message to show. */
type AddProperty = (name: string, type: TagPropertyType) => Promise<void>

interface AddPropertyPopoverProps {
  onAdd: AddProperty
  /** Open the full schema dialog — options, targets, rollups, formulas. */
  onEditSchema: () => void
  /** The trigger's accessible name; its look is `triggerClassName` + `children`. */
  triggerLabel: string
  triggerTitle?: string
  triggerClassName: string
  children: ReactNode
  placeholder?: string
  align?: 'start' | 'end'
  sideOffset?: number
}

/**
 * The types a column can be born as from the header alone. The derived and
 * configured types (rollup, reverse, formula) need the dialog: they are not
 * a name and a type, they are a small program.
 */
export const INLINE_TYPES: readonly TagPropertyType[] = [
  'text',
  'number',
  'checkbox',
  'date',
  'select',
  'multiselect',
  'status',
  'url',
  'email',
  'phone',
  'rating',
  'relation',
  'relations',
  'person',
  'files',
  'created',
  'updated',
]

const INLINE_TYPE_LABELS = Object.fromEntries(
  INLINE_TYPES.map((type) => [type, PROPERTY_TYPE_LABELS[type]]),
) as Record<TagPropertyType, string>

export interface AddPropertyForm {
  name: string
  type: TagPropertyType
  error: string | null
  canSubmit: boolean
  setName: (name: string) => void
  setType: (type: TagPropertyType) => void
  submit: (event: FormEvent) => Promise<void>
  reset: () => void
}

/**
 * The state of every "add a property" surface (table header, note fields,
 * iPhone sheet): a name, a type, one save in flight, and the rejection to
 * show. `onAdded` runs after a successful add, before the form resets.
 */
export function useAddPropertyForm(onAdd: AddProperty, onAdded: () => void): AddPropertyForm {
  const [name, setNameState] = useState('')
  const [type, setType] = useState<TagPropertyType>('text')
  const [error, setError] = useState<string | null>(null)
  const [saving, setSaving] = useState(false)

  const reset = (): void => {
    setNameState('')
    setType('text')
    setError(null)
    setSaving(false)
  }

  const canSubmit = name.trim() !== '' && !saving

  const submit = async (event: FormEvent): Promise<void> => {
    event.preventDefault()
    if (!canSubmit) {
      return
    }
    setSaving(true)
    try {
      await onAdd(name, type)
      onAdded()
      reset()
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : String(cause))
      setSaving(false)
    }
  }

  const setName = (next: string): void => {
    setNameState(next)
    setError(null)
  }

  return { name, type, error, canSubmit, setName, setType, submit, reset }
}

/**
 * A name and a type, Enter, and the property exists — the Notion gesture.
 * "More options" hands the rest to the schema dialog. Used by the table
 * header's "+" and the note panel's "Add a property" row.
 */
export function AddPropertyPopover({
  onAdd,
  onEditSchema,
  triggerLabel,
  triggerTitle,
  triggerClassName,
  children,
  placeholder = 'Property name',
  align = 'end',
  sideOffset = 6,
}: AddPropertyPopoverProps): ReactElement {
  const [open, setOpen] = useState(false)
  const form = useAddPropertyForm(onAdd, () => setOpen(false))

  return (
    <Popover
      open={open}
      onOpenChange={(next) => {
        setOpen(next)
        if (!next) {
          form.reset()
        }
      }}
    >
      <PopoverTrigger aria-label={triggerLabel} title={triggerTitle} className={triggerClassName}>
        {children}
      </PopoverTrigger>
      <PopoverContent align={align} sideOffset={sideOffset} className="w-64 p-2">
        <form onSubmit={(event) => void form.submit(event)} className="flex flex-col gap-1.5">
          <Input
            autoFocus
            aria-label="Property name"
            placeholder={placeholder}
            value={form.name}
            onChange={(event) => form.setName(event.target.value)}
            className="h-7 text-sm"
          />
          <Select
            value={form.type}
            items={INLINE_TYPE_LABELS}
            onValueChange={(value) => {
              const parsed = tagPropertyTypeSchema.safeParse(value)
              if (parsed.success) {
                form.setType(parsed.data)
              }
            }}
          >
            <SelectTrigger aria-label="Property type" data-size="sm" className="w-full">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              {INLINE_TYPES.map((entry) => (
                <SelectItem key={entry} value={entry}>
                  {PROPERTY_TYPE_LABELS[entry]}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
          {form.error === null ? null : (
            <p role="alert" className="text-xs text-destructive">
              {form.error}
            </p>
          )}
          <div className="flex items-center justify-between pt-0.5">
            <button
              type="button"
              onClick={() => {
                setOpen(false)
                form.reset()
                onEditSchema()
              }}
              className="text-xs text-text-muted transition-colors hover:text-text"
            >
              More options…
            </button>
            <button
              type="submit"
              disabled={!form.canSubmit}
              className="rounded-full bg-accent-soft px-2.5 py-1 text-xs font-medium text-accent-soft-text transition-opacity hover:opacity-80 disabled:opacity-50"
            >
              Add
            </button>
          </div>
        </form>
      </PopoverContent>
    </Popover>
  )
}
