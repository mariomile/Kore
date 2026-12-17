/**
 * Whether a pass is filling an index that has no complete projection to
 * answer from: the first index of a vault, or a rebuild after its wipe.
 *
 * While one runs, the index not knowing a name says nothing about the vault.
 * Most notes have not been read yet, and one of them may answer to that name
 * through an alias or a title that no file listing shows. A caller about to
 * create a note because nothing claims its name asks {@link isIndexFilling}
 * first: the note it would create takes the name at the title tier, and the
 * real one loses its links for good.
 *
 * Kept in memory, per process, on purpose. The stored projection stamp
 * cannot stand in for it: an index holding a note that never projects stays
 * unstamped after its pass ends, and would refuse creation forever.
 */

/** Passes filling an index from empty right now (a superseded one can overlap its successor). */
let fills = 0

/** Is a pass filling the index from empty right now? */
export function isIndexFilling(): boolean {
  return fills > 0
}

/** Run `fill`, a pass that fills the index from empty, marked as in flight until it settles. */
export async function whileIndexFills<T>(fill: () => Promise<T>): Promise<T> {
  fills += 1
  try {
    return await fill()
  } finally {
    fills -= 1
  }
}
