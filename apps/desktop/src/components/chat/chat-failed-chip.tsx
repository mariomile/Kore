import { useState, type ReactElement } from 'react'
import { ChevronDown, ChevronRight, Restart } from '@/components/icons'
import { Marker, MarkerContent, MarkerIcon } from '@/components/ui/marker'
import { ChatErrorDetail } from './chat-activity-fold'

/** How a failed call reads when its tool has a name people know. */
const TOOL_LABELS: Record<string, string> = {
  search_notes: 'search',
  read_notes: 'read notes',
  read_assets: 'read attachments',
  list_recent_notes: 'list recent notes',
  list_daily_notes: 'list daily notes',
  list_collection: 'list the collection',
  set_note_property: 'set a property',
  edit_note: 'edit a note',
  list_tags: 'list the types',
  list_tag_icons: 'look up icons',
  set_tag_icon: 'set an icon',
  set_tag_schema: 'set type properties',
  set_note_type: 'set a type',
  open_web_page: 'open the page',
  read_web_page: 'read the page',
  remember: 'save a memory',
  forget: 'forget',
  open_loop: 'open a loop',
  update_loop: 'update a loop',
  close_loop: 'close a loop',
  record_decision: 'record the decision',
  log_episode: 'log the episode',
}

/** `list_collection` → `list the collection`; an unknown tool keeps its name, spaced. */
export function failedToolLabel(name: string): string {
  return TOOL_LABELS[name] ?? name.replaceAll(/[_-]+/g, ' ').trim()
}

interface ChatFailedChipProps {
  /** The tool the model called. */
  name: string
  /** The error, shown only when the user opens the chip. */
  error: string
}

/**
 * A tool call that failed before it ran: one quiet line in the activity
 * list, the same tone as every other chip. The agent almost always fixes
 * the call and goes on, so the raw error never leads; it opens on a click.
 */
export function ChatFailedChip({ name, error }: ChatFailedChipProps): ReactElement {
  const [open, setOpen] = useState(false)
  const Chevron = open ? ChevronDown : ChevronRight
  return (
    <div className="flex min-w-0 flex-col gap-1">
      <Marker className="kore-chat-activity text-xs text-text-muted">
        <MarkerIcon>
          <Restart aria-hidden className="size-3.5" />
        </MarkerIcon>
        <MarkerContent className="min-w-0">
          <button
            type="button"
            aria-expanded={open}
            onClick={() => setOpen(!open)}
            className="inline-flex min-w-0 items-center gap-1 rounded-md hover:text-text"
          >
            <span className="truncate">Couldn’t {failedToolLabel(name)}</span>
            <Chevron aria-hidden className="size-3.5 shrink-0" />
          </button>
        </MarkerContent>
      </Marker>
      {open ? <ChatErrorDetail error={error} className="ml-6" /> : null}
    </div>
  )
}
