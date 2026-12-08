import { describe, expect, it } from 'vitest'
import {
  movedVaultPin,
  pinnedPlaces,
  storedVaultPins,
  toggledVaultPin,
  vaultPinKey,
  withVaultPins,
  type VaultPin,
} from './vault-pins'

describe('vault pins', () => {
  it('reads folder and type pins in order, folding types and dropping junk and repeats', () => {
    const pins = storedVaultPins({
      pinned: [
        { folder: 'daily', label: 'Daily' },
        { type: 'Person' },
        { folder: '' },
        'People',
        { folder: 'daily' },
        { type: 'person' },
        { folder: 'CRM/People' },
      ],
    })
    expect(pins).toEqual([
      { folder: 'daily', label: 'Daily' },
      { type: 'person' },
      { folder: 'CRM/People' },
    ])
    expect(storedVaultPins({})).toEqual([])
    expect(storedVaultPins({ pinned: 'daily' })).toEqual([])
  })

  it('writes pins back keeping every other key, and drops the key when empty', () => {
    const vault = { daily: { folder: 'daily', format: 'YYYY-MM-DD' }, pinned: [] }
    expect(withVaultPins(vault, [{ type: 'person' }])).toEqual({
      daily: vault.daily,
      pinned: [{ type: 'person' }],
    })
    expect(withVaultPins(vault, [])).toEqual({ daily: vault.daily })
  })

  it('toggles a pin and moves one onto another', () => {
    const a: VaultPin = { folder: 'Inbox' }
    const b: VaultPin = { type: 'person' }
    const c: VaultPin = { folder: 'Active/Projects' }
    expect(toggledVaultPin([a], b)).toEqual([a, b])
    expect(toggledVaultPin([a, b], { type: 'Person' })).toEqual([a])
    expect(movedVaultPin([a, b, c], vaultPinKey(c), vaultPinKey(a))).toEqual([c, a, b])
    expect(movedVaultPin([a, b], 'folder:nope', vaultPinKey(a))).toEqual([a, b])
  })
})

describe('pinnedPlaces', () => {
  const tree = {
    path: '',
    name: '',
    notes: [],
    noteCount: 5,
    folders: [
      {
        path: 'CRM',
        name: 'CRM',
        notes: [],
        noteCount: 3,
        folders: [{ path: 'CRM/People', name: 'People', notes: [], folders: [], noteCount: 3 }],
      },
    ],
  }
  const types = [{ key: 'person', tag: 'Person', name: 'Person', count: 12, children: [] }]

  it('draws folder and type pins in order, with labels, counts and icons', () => {
    const places = pinnedPlaces(
      [{ type: 'person' }, { folder: 'CRM/People', label: 'People ⭐' }, { type: 'meeting' }],
      {
        tree,
        types,
        typeIcons: new Map([['person', 'user']]),
        folderIcons: new Map([['crm/people', 'user']]),
      },
    )
    expect(places).toEqual([
      {
        key: 'type:person',
        pin: { type: 'person' },
        kind: 'type',
        target: 'Person',
        label: 'Person',
        count: 12,
        icon: 'user',
      },
      {
        key: 'folder:CRM/People',
        pin: { folder: 'CRM/People', label: 'People ⭐' },
        kind: 'folder',
        target: 'CRM/People',
        label: 'People ⭐',
        count: 3,
        icon: 'user',
      },
      {
        key: 'type:meeting',
        pin: { type: 'meeting' },
        kind: 'type',
        target: 'meeting',
        label: 'Meeting',
        count: 0,
        icon: undefined,
      },
    ])
  })

  it('skips a folder that is gone, and every folder while the tree loads', () => {
    const sources = { types, typeIcons: new Map(), folderIcons: new Map() }
    expect(pinnedPlaces([{ folder: 'Archive' }], { ...sources, tree })).toEqual([])
    expect(pinnedPlaces([{ folder: 'CRM' }], { ...sources, tree: null })).toEqual([])
  })
})
