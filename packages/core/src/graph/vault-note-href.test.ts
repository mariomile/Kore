import { describe, expect, it } from 'vitest'
import { vaultNoteHref } from './note-reference'

const ROOT = '/Users/mario/Vaults/marioverse.ai'

describe('vaultNoteHref', () => {
  it('reads a relative href from the vault root', () => {
    expect(vaultNoteHref('Active/Projects/Captoo.io.md', ROOT)).toBe(
      '/Active/Projects/Captoo.io.md',
    )
  })

  it('keeps a vault-root href as it is', () => {
    expect(vaultNoteHref('/CRM/Captoo.md#Contatti', ROOT)).toBe('/CRM/Captoo.md#Contatti')
  })

  it('turns an absolute path inside the vault into a vault-root href', () => {
    expect(vaultNoteHref(`${ROOT}/CRM/Companies/Captoo.md`, ROOT)).toBe('/CRM/Companies/Captoo.md')
    expect(vaultNoteHref('/Users/mario/Vaults/marioverse.ai/Active/Casa%20Roma.md', ROOT)).toBe(
      '/Active/Casa%20Roma.md',
    )
  })

  it('accepts a file:// URL into the vault', () => {
    expect(vaultNoteHref(`file://${ROOT}/Active/Plan.md`, ROOT)).toBe('/Active/Plan.md')
  })

  it('refuses web links and files outside the vault', () => {
    expect(vaultNoteHref('https://captoo.io', ROOT)).toBeNull()
    expect(vaultNoteHref('file:///etc/hosts', ROOT)).toBeNull()
    expect(vaultNoteHref(String.raw`C:\Windows\x.md`, ROOT)).toBeNull()
  })

  it('reads a Windows path inside a Windows vault', () => {
    expect(vaultNoteHref(String.raw`C:\Vault\Active\Plan.md`, String.raw`C:\Vault`)).toBe(
      '/Active/Plan.md',
    )
  })
})
