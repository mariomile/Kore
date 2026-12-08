import { describe, expect, it } from 'vitest'
import type { TagProperty } from '@kore/core'
import {
  availableTypeViews,
  mobileColumnWidth,
  mobileTypeView,
  storedTypeView,
} from './mobile-type-view'

describe('mobileTypeView', () => {
  it('opens the Mac’s board and grid as the phone’s board and gallery', () => {
    expect(mobileTypeView('board')).toBe('board')
    expect(mobileTypeView('grid')).toBe('gallery')
    expect(mobileTypeView('table')).toBe('table')
  })

  it('opens the Mac’s calendar as the phone’s calendar', () => {
    expect(mobileTypeView('calendar')).toBe('calendar')
  })

  it('writes the gallery back as the grid both devices share', () => {
    expect(storedTypeView('gallery')).toBe('grid')
    expect(storedTypeView('board')).toBe('board')
    expect(storedTypeView('table')).toBe('table')
  })
})

describe('mobileColumnWidth', () => {
  it('gives a checkbox a narrow column and text a wide one', () => {
    const checkbox: TagProperty = { name: 'Done', key: 'done', type: 'checkbox' }
    const text: TagProperty = { name: 'Notes', key: 'notes', type: 'text' }
    expect(mobileColumnWidth(checkbox)).toBeLessThan(mobileColumnWidth(text))
  })
})

describe('availableTypeViews', () => {
  it('offers the board, calendar and timeline only when the type can show them', () => {
    expect(availableTypeViews({ boardAvailable: true, calendarAvailable: true })).toEqual([
      'table',
      'board',
      'calendar',
      'timeline',
      'gallery',
    ])
    expect(availableTypeViews({ boardAvailable: false, calendarAvailable: false })).toEqual([
      'table',
      'gallery',
    ])
  })
})
