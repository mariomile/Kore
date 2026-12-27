import { folderRange } from './linked-notes'

/** Collects a statement's values, each under the `?N` it goes by: D1 binds 100 at most, so one that comes again keeps its own. */
export class Values {
  readonly all: (string | number)[] = []

  add(value: string | number): string {
    if (!this.all.includes(value)) {
      this.all.push(value)
    }
    return `?${this.all.indexOf(value) + 1}`
  }
}

/** A path of the vault as a device's disk may spell it: accents reach Kore Cloud either way. */
export function spellingsOf(place: string): string[] {
  return [...new Set([place.normalize('NFC'), place.normalize('NFD')])]
}

/** SQL for whether `path` is `place`, a note, or in it, a folder, spelled just like that. */
export function isAt(path: string, place: string, values: Values): string {
  const [start, end] = folderRange(place)
  return place.endsWith('.md')
    ? `${path} = ${values.add(place)}`
    : `(${path} >= ${values.add(start)} AND ${path} < ${values.add(end)})`
}

/** SQL for whether `path` is at any of `places`, folders or paths of notes. */
export function isAtAny(path: string, places: readonly string[], values: Values): string {
  const tests = places.flatMap(spellingsOf).map((place) => isAt(path, place, values))
  return `(${tests.join(' OR ')})`
}
