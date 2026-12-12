import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { getOperations, resetOperations } from '@/lib/operations'
import { reportUnavailableNoteTitle } from './unavailable-note-feedback'

beforeEach(() => {
  vi.useFakeTimers()
  resetOperations()
})
afterEach(() => {
  vi.useRealTimers()
  resetOperations()
})

function shown(): Array<{ label: string; status: string; message: string | null }> {
  return getOperations().map(({ label, status, message }) => ({ label, status, message }))
}

describe('reportUnavailableNoteTitle', () => {
  it('fails an open whose matching note cannot be read on this device', () => {
    reportUnavailableNoteTitle('open', 'Business ideas')

    expect(shown()).toEqual([
      {
        label: 'Opening link',
        status: 'failed',
        message:
          'Couldn’t open “Business ideas” because a matching note is currently unavailable. Try again when it is available on this device.',
      },
    ])
  })

  it('fails a create that an unreadable note may already answer', () => {
    reportUnavailableNoteTitle('create', 'Business ideas')

    expect(shown()).toEqual([
      {
        label: 'Creating note',
        status: 'failed',
        message:
          'Couldn’t create “Business ideas” while a potentially matching note is unavailable. Try again when it is available on this device.',
      },
    ])
  })

  it.each([
    { action: 'open', label: 'Opening link' },
    { action: 'create', label: 'Creating note' },
  ] as const)(
    'says "not yet", as a notice, when a $action waits for the first read of the vault',
    ({ action, label }) => {
      reportUnavailableNoteTitle(action, 'Business ideas', 'indexing')

      expect(shown()).toEqual([
        {
          label,
          status: 'warning',
          message: 'Kore is still preparing your notes. Try “Business ideas” again in a moment.',
        },
      ])
    },
  )
})
