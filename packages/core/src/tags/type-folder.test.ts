import { describe, expect, it } from 'vitest'
import {
  isFolderNoteHome,
  typedNoteFolder,
  typeHomeFolder,
  withTypeHomeFolder,
} from './type-folder'

describe('typedNoteFolder', () => {
  it('uses a plain home as is', () => {
    expect(typedNoteFolder('CRM/People', 'Ada')).toBe('CRM/People')
    expect(isFolderNoteHome('CRM/People')).toBe(false)
  })

  it('gives each note its own folder under a {title} home', () => {
    expect(typedNoteFolder('Active/Projects/{title}', 'Kore Cloud')).toBe(
      'Active/Projects/Kore Cloud',
    )
    expect(typeHomeFolder('Active/Projects/{title}')).toBe('Active/Projects')
  })
})

describe('withTypeHomeFolder', () => {
  it('moves the home, keeping a per-note layout and clearing to null', () => {
    expect(withTypeHomeFolder(null, 'Courses')).toBe('Courses')
    expect(withTypeHomeFolder('Old', 'Courses')).toBe('Courses')
    expect(withTypeHomeFolder('Old/{title}', 'Courses')).toBe('Courses/{title}')
    expect(withTypeHomeFolder('Old/{title}', null)).toBeNull()
  })
})
