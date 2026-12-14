import { describe, expect, it, vi } from 'vitest'
import { getVaultLayout } from '@kore/core'

const surface = vi.hoisted(() => ({ mobile: false }))
vi.mock('@/lib/platform-surface', () => ({ isMobileSurface: () => surface.mobile }))

const { notePropertiesShown } = await import('./note-properties-shown')

const empty = { tags: [], properties: [] }

describe('notePropertiesShown', () => {
  it('offers only "Add a tag" on a desktop note with nothing yet', () => {
    expect(notePropertiesShown('notes/a.md', empty)).toBe('bare')
  })

  it('keeps a phone plain note and every template a clean sheet', () => {
    surface.mobile = true
    expect(notePropertiesShown('notes/a.md', empty)).toBe('none')
    surface.mobile = false
    expect(notePropertiesShown(`${getVaultLayout().templatesFolder}/Meeting.md`, empty)).toBe(
      'none',
    )
  })

  it('shows the rows once the note has a tag', () => {
    const tags = [{ tagKey: 'project' }] as never
    expect(notePropertiesShown('notes/a.md', { tags, properties: [] })).toBe('fields')
  })
})
