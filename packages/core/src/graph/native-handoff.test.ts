import { expect, it } from 'vitest'
import { handoffVaults } from './native-handoff'

const LOCAL =
  '/var/mobile/Containers/Data/Application/1B2C3D4E-0000-4000-8000-000000000001/Documents'
const ICLOUD = '/private/var/mobile/Library/Mobile Documents/iCloud~app~kore/Documents/Work'
const storage = { localRoot: LOCAL, icloudGraphRoots: [ICLOUD] }

it('leaves behind only what Kore Cloud holds of the vault it syncs', () => {
  const synced = { root: `/private${LOCAL}`, held: ['notes/open.md'] }
  expect(handoffVaults(storage, synced)).toEqual([
    { root: LOCAL, name: 'Kore', leave: ['notes/open.md'] },
    { root: ICLOUD, name: 'Work', leave: null },
  ])
})

it('hands over the whole of a vault that is only on this iPhone', () => {
  expect(handoffVaults(storage, null).map((vault) => vault.leave)).toEqual([[], null])
})
