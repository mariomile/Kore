import { describe, expect, it } from 'vitest'
import { noteInVault, pathInVault } from './vault-path'

describe('pathInVault', () => {
  it('takes a path inside the vault only', () => {
    expect(pathInVault('System')).toBe('System')
    expect(pathInVault('CRM/People')).toBe('CRM/People')
    expect(pathInVault(' ./Brain/ ')).toBe('Brain')
    for (const bad of ['', '/abs', 'a/../b', 'a/./b', 'a//b', String.raw`a\b`, '..', './']) {
      expect(pathInVault(bad)).toBeNull()
    }
  })
})

describe('noteInVault', () => {
  it('gives a note one path, however it is written', () => {
    for (const written of ['People/Ana', './People/Ana.md', 'People/Ana.md/', ' People/Ana/ ']) {
      expect(noteInVault(written)).toBe('People/Ana.md')
    }
    expect(noteInVault('CV.old')).toBe('CV.old.md')
    for (const bad of ['', '.', './', '..', 'People/.md', '../Ana.md', '/Ana.md']) {
      expect(noteInVault(bad)).toBeNull()
    }
  })
})
