import type { NoteStore, StoredNote } from './store'

/** Vault-root files that hold the user's rules for agents, in priority order. */
export const CONTRACT_PATHS = ['AGENTS.md', 'CLAUDE.md'] as const

/** The vault's agent contract note, if it has one. */
export async function vaultContract(store: NoteStore): Promise<StoredNote | null> {
  for (const path of CONTRACT_PATHS) {
    const note = await store.get(path)
    if (note !== null && note.source.trim() !== '') {
      return note
    }
  }
  return null
}
