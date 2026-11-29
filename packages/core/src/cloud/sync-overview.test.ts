import { describe, expect, it } from 'vitest'
import { cloudOverviewStatus } from './sync-overview'

describe('cloudOverviewStatus', () => {
  it('maps every engine state to the provider-neutral line', () => {
    expect(cloudOverviewStatus({ state: 'idle', syncedAt: 5 }, 1)).toEqual({
      state: 'in-sync',
      lastChangeAt: 5,
    })
    expect(cloudOverviewStatus({ state: 'idle', syncedAt: null }, 1).lastChangeAt).toBe(1)
    expect(cloudOverviewStatus({ state: 'syncing' }, 1).state).toBe('syncing')
    expect(cloudOverviewStatus({ state: 'offline', message: 'down' }, 1)).toEqual({
      state: 'offline',
      lastChangeAt: 1,
      message: 'down',
    })
    expect(
      cloudOverviewStatus(
        { state: 'paused', direction: 'incoming', deleted: 120, tracked: 400 },
        null,
      ).pausedDeletion,
    ).toEqual({ direction: 'incoming', deleted: 120, tracked: 400 })
  })
})
