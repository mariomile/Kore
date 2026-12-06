/**
 * A fixed number of seats for live HTML pages. Every running page is a
 * whole document with its own scripts, and they all share the webview's one
 * content process: on iPhone a grid of AI-made pages (chart libraries,
 * decks of full-size pictures) ran that process out of memory, iOS killed
 * it, and the app reloaded from its splash. A card takes a seat before its
 * page mounts and gives it back when it scrolls away; a card that finds
 * every seat taken waits, first come first served, with its icon on.
 */
export interface LivePageSlots {
  /**
   * Asks for a seat. `onGrant` runs once one is free (at once when one
   * already is). The returned function gives the seat back, or leaves the
   * queue when none was granted yet; calling it again does nothing.
   */
  request: (onGrant: () => void) => () => void
}

export function createLivePageSlots(limit: number): LivePageSlots {
  let taken = 0
  const waiting: Array<() => void> = []

  function seatNext(): void {
    while (taken < limit) {
      const next = waiting.shift()
      if (next === undefined) {
        return
      }
      taken += 1
      next()
    }
  }

  return {
    request(onGrant) {
      let state: 'waiting' | 'seated' | 'gone' = 'waiting'
      const seat = (): void => {
        state = 'seated'
        onGrant()
      }
      waiting.push(seat)
      seatNext()
      return () => {
        if (state === 'seated') {
          taken -= 1
        } else if (state === 'waiting') {
          waiting.splice(waiting.indexOf(seat), 1)
        }
        state = 'gone'
        seatNext()
      }
    },
  }
}
