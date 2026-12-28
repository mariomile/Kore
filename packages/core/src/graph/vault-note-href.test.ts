import { describe, expect, it } from 'vitest'
import { vaultNoteHref } from './note-reference'

const ROOT = '/Users/marta/Vaults/homevault.ai'

describe('vaultNoteHref', () => {
  it('reads a relative href from the vault root', () => {
    expect(vaultNoteHref('Active/Projects/Canopy.io.md', ROOT)).toBe(
      '/Active/Projects/Canopy.io.md',
    )
  })

  it('keeps a vault-root href as it is', () => {
    expect(vaultNoteHref('/CRM/Canopy.md#Contatti', ROOT)).toBe('/CRM/Canopy.md#Contatti')
  })

  it('turns an absolute path inside the vault into a vault-root href', () => {
    expect(vaultNoteHref(`${ROOT}/CRM/Companies/Canopy.md`, ROOT)).toBe('/CRM/Companies/Canopy.md')
    expect(vaultNoteHref('/Users/marta/Vaults/homevault.ai/Active/Home%20Plan.md', ROOT)).toBe(
      '/Active/Home%20Plan.md',
    )
  })

  it('accepts a file:// URL into the vault', () => {
    expect(vaultNoteHref(`file://${ROOT}/Active/Plan.md`, ROOT)).toBe('/Active/Plan.md')
  })

  it('refuses web links and files outside the vault', () => {
    expect(vaultNoteHref('https://canopy.example', ROOT)).toBeNull()
    expect(vaultNoteHref('file:///etc/hosts', ROOT)).toBeNull()
    expect(vaultNoteHref(String.raw`C:\Windows\x.md`, ROOT)).toBeNull()
  })

  it('reads a Windows path inside a Windows vault', () => {
    expect(vaultNoteHref(String.raw`C:\Vault\Active\Plan.md`, String.raw`C:\Vault`)).toBe(
      '/Active/Plan.md',
    )
  })
})
