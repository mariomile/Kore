import { describe, expect, it } from 'vitest'
import { createDeletionHold, isMassDeletion, pairMoves } from './mass-deletion'

function isDeletion(write: { deleted: boolean }): boolean {
  return write.deleted
}

function writes(deleted: number, kept: number): { deleted: boolean }[] {
  return [
    ...Array.from({ length: deleted }, () => ({ deleted: true })),
    ...Array.from({ length: kept }, () => ({ deleted: false })),
  ]
}

describe('isMassDeletion', () => {
  it('asks from 20 deletions on, whatever the vault size', () => {
    expect(isMassDeletion(19)).toBe(false)
    expect(isMassDeletion(20)).toBe(true)
  })
})

describe('createDeletionHold', () => {
  it('keeps 20 deletions back even in a large vault', () => {
    expect(createDeletionHold().split(writes(20, 0), isDeletion).held).toHaveLength(20)
    expect(createDeletionHold().split(writes(19, 0), isDeletion).held).toHaveLength(0)
  })

  it('lets a few deletions through', () => {
    const { send, held } = createDeletionHold().split(writes(3, 2), isDeletion)
    expect(send).toHaveLength(5)
    expect(held).toHaveLength(0)
  })

  it('keeps a mass deletion back as one set and lets the rest through', () => {
    const { send, held } = createDeletionHold().split(writes(150, 2), isDeletion)
    expect(send).toHaveLength(2)
    expect(held).toHaveLength(150)
  })

  it('keeps holding even small deletions until the user says yes', () => {
    const hold = createDeletionHold()
    hold.hold()
    expect(hold.split(writes(1, 1), isDeletion).held).toHaveLength(1)
    hold.release()
    expect(hold.split(writes(1, 1), isDeletion).held).toHaveLength(0)
  })
})

describe('pairMoves', () => {
  it('pairs each deletion with a creation of the same name elsewhere, once', () => {
    expect(
      pairMoves(['Old/a.md', 'Old/b.md', 'x/a.md', 'gone.md'], ['New/a.md', 'New/b.md', 'kept.md']),
    ).toEqual(
      new Map([
        ['Old/a.md', 'New/a.md'],
        ['Old/b.md', 'New/b.md'],
      ]),
    )
  })
})
