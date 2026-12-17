import type { ResolveOrCreateNoteResult } from '@kore/core'
import { startOperation } from '@/lib/operations'

type UnavailableReason = Extract<ResolveOrCreateNoteResult, { kind: 'unavailable' }>['reason']

/** What the user was doing when a title could not be settled, and how each refusal reads. */
const REFUSALS = {
  open: {
    label: 'Opening link',
    unreadable: (title: string) =>
      `Couldn’t open “${title}” because a matching note is currently unavailable. Try again when it is available on this device.`,
  },
  create: {
    label: 'Creating note',
    unreadable: (title: string) =>
      `Couldn’t create “${title}” while a potentially matching note is unavailable. Try again when it is available on this device.`,
  },
} as const

/**
 * The one user-visible refusal for an `unavailable` title resolution
 * (`resolveOrCreateNoteWithTitle`): the note was neither opened nor created.
 *
 * Usually a matching note cannot be read on this device (an iCloud
 * placeholder, a failed read), which is a failure. While a vault is read for
 * the first time (`reason: 'indexing'`) the answer is only "not yet": Kore
 * cannot tell whether a note already has the name, and says so as a notice.
 */
export function reportUnavailableNoteTitle(
  action: keyof typeof REFUSALS,
  title: string,
  reason?: UnavailableReason,
): void {
  const refusal = REFUSALS[action]
  const operation = startOperation(refusal.label)
  if (reason === 'indexing') {
    operation.warn(`Kore is still preparing your notes. Try “${title}” again in a moment.`)
  } else {
    operation.fail(refusal.unreadable(title))
  }
}
