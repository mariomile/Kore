import { describe, expect, it } from 'vitest'
import { semanticSearchPhase, semanticSearchStatusLabel } from './semantic-phase'

const base = { enabled: true, waitingForUnmetered: false, progress: null }

describe('semanticSearchPhase', () => {
  it('is off while the setting is off, whatever the runtime does', () => {
    expect(
      semanticSearchPhase({ ...base, enabled: false, status: { status: 'ready', model: 'm' } }),
    ).toEqual({ kind: 'off' })
  })

  it('reports the download as a fraction, then preparing while the model loads', () => {
    const downloading = semanticSearchPhase({
      ...base,
      status: { status: 'loading', progress: { downloaded: 25, total: 100 } },
    })
    expect(downloading).toEqual({ kind: 'downloading', fraction: 0.25 })
    expect(semanticSearchStatusLabel(downloading)).toBe('Downloading 25%')
    expect(
      semanticSearchPhase({
        ...base,
        status: { status: 'loading', progress: { downloaded: 100, total: 100 } },
      }),
    ).toEqual({ kind: 'preparing' })
  })

  it('waits for Wi-Fi only while the load is held back', () => {
    const status = { status: 'uninitialized' } as const
    expect(semanticSearchPhase({ ...base, status, waitingForUnmetered: true })).toEqual({
      kind: 'waiting',
    })
    expect(semanticSearchPhase({ ...base, status })).toEqual({ kind: 'preparing' })
  })

  it('shows indexing until the backfill reaches the last note', () => {
    const status = { status: 'unloaded', model: 'm' } as const
    expect(semanticSearchPhase({ ...base, status, progress: { done: 3, total: 10 } })).toEqual({
      kind: 'indexing',
      done: 3,
      total: 10,
    })
    expect(semanticSearchPhase({ ...base, status, progress: { done: 10, total: 10 } })).toEqual({
      kind: 'ready',
    })
  })

  it('carries the failure message', () => {
    expect(
      semanticSearchPhase({ ...base, status: { status: 'failed', message: 'offline' } }),
    ).toEqual({ kind: 'failed', message: 'offline' })
  })
})
