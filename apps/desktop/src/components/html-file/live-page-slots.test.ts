import { describe, expect, it } from 'vitest'
import { createLivePageSlots, type LivePageSlots } from './live-page-slots'

/** Requests a seat for each name, recording the order seats are granted in. */
function seatLog(slots: LivePageSlots) {
  const seated: string[] = []
  const ask = (name: string): (() => void) =>
    slots.request(() => {
      seated.push(name)
    })
  return { seated, ask }
}

describe('createLivePageSlots', () => {
  it('seats up to the limit at once and the next in line when one leaves', () => {
    const { seated, ask } = seatLog(createLivePageSlots(2))
    const releaseA = ask('a')
    ask('b')
    ask('c')
    ask('d')
    expect(seated).toEqual(['a', 'b'])
    releaseA()
    expect(seated).toEqual(['a', 'b', 'c'])
  })

  it('drops a card that leaves before its turn, and ignores a second release', () => {
    const { seated, ask } = seatLog(createLivePageSlots(1))
    const releaseA = ask('a')
    const leaveB = ask('b')
    ask('c')
    leaveB()
    releaseA()
    releaseA()
    expect(seated).toEqual(['a', 'c'])
    // c holds the only seat: a double release must not have freed a second one.
    ask('d')
    expect(seated).toEqual(['a', 'c'])
  })
})
