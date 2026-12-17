import { describe, expect, it } from 'vitest'
import {
  choosePrimary,
  cloudOverviewStatus,
  gitOverviewStatus,
  overviewDevices,
  syncSummary,
} from './sync-overview'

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
        { state: 'paused', direction: 'incoming', deleted: 120, tracked: 400, paths: ['a.md'] },
        null,
      ).pausedDeletion,
    ).toEqual({ direction: 'incoming', deleted: 120, tracked: 400, paths: ['a.md'] })
  })
})

describe('choosePrimary', () => {
  it('prefers Kore Cloud, then GitHub, then iCloud', () => {
    expect(choosePrimary({ koreCloud: true, github: true, icloud: true })).toBe('kore-cloud')
    expect(choosePrimary({ koreCloud: false, github: true, icloud: true })).toBe('github')
    expect(choosePrimary({ koreCloud: false, github: false, icloud: true })).toBe('icloud')
    expect(choosePrimary({ koreCloud: false, github: false, icloud: false })).toBe('off')
  })
})

describe('gitOverviewStatus', () => {
  it('shows a held mass deletion as paused and other errors as errors', () => {
    expect(gitOverviewStatus({ state: 'idle' }).state).toBe('in-sync')
    expect(
      gitOverviewStatus({ state: 'error', errorKind: 'massDeletion', message: 'held' }).state,
    ).toBe('paused')
    expect(gitOverviewStatus({ state: 'error', errorKind: 'auth', message: 'sign in' })).toEqual({
      state: 'error',
      lastChangeAt: null,
      message: 'sign in',
    })
  })
})

describe('overviewDevices', () => {
  const phone = {
    id: 'd1',
    name: 'iPhone',
    kind: 'iphone' as const,
    createdAt: '2026-11-29T10:00:00.000Z',
    lastSeenAt: '2026-11-29T11:00:00.000Z',
  }

  it('puts the owner Mac first as this device', () => {
    expect(overviewDevices([phone], { role: 'owner', deviceId: null }, 7)).toEqual([
      { id: null, name: 'This Mac', kind: 'mac', lastSeenAt: 7, isThisDevice: true },
      {
        id: 'd1',
        name: 'iPhone',
        kind: 'iphone',
        lastSeenAt: Date.parse(phone.lastSeenAt),
        isThisDevice: false,
      },
    ])
  })

  it('marks a paired device by its id', () => {
    expect(overviewDevices([phone], { role: 'device', deviceId: 'd1' }, 7)[0]?.isThisDevice).toBe(
      true,
    )
  })
})

describe('syncSummary', () => {
  it('names the method that carries the vault, Off only when none does', () => {
    expect(syncSummary('kore-cloud', null)).toBe('Kore Cloud')
    expect(syncSummary('kore-cloud', { state: 'in-sync', lastChangeAt: 1 })).toBe('Kore Cloud')
    expect(syncSummary('kore-cloud', { state: 'syncing', lastChangeAt: null })).toBe('Kore Cloud')
    expect(syncSummary('github', { state: 'in-sync', lastChangeAt: null })).toBe('GitHub')
    expect(syncSummary('icloud', null)).toBe('iCloud Drive')
    expect(syncSummary('off', null)).toBe('Off')
  })

  it('shows the state instead when it needs the user', () => {
    expect(syncSummary('kore-cloud', { state: 'offline', lastChangeAt: null })).toBe('Offline')
    expect(syncSummary('kore-cloud', { state: 'paused', lastChangeAt: null })).toBe('Paused')
    expect(syncSummary('github', { state: 'error', lastChangeAt: null })).toBe('Needs a look')
  })
})
