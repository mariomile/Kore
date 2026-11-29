import { describe, expect, it } from 'vitest'
import { pairingLink, parsePairingLink } from './pairing'

const invite = {
  url: 'https://kore-cloud.me.workers.dev',
  code: 'ab'.repeat(24),
}

describe('pairing links', () => {
  it('round-trips an invite', () => {
    expect(parsePairingLink(pairingLink(invite))).toEqual(invite)
  })

  it('refuses links that are not a Kore Cloud invite', () => {
    const query = (url: string, code: string) => `kore://pair?${new URLSearchParams({ url, code })}`
    expect(parsePairingLink('kore://today')).toBeNull()
    expect(parsePairingLink('https://pair?url=x&code=y')).toBeNull()
    expect(parsePairingLink(query('http://kore.example', invite.code))).toBeNull()
    expect(parsePairingLink(query('https://u:p@kore.example', invite.code))).toBeNull()
    expect(parsePairingLink(query(invite.url, 'not-hex'))).toBeNull()
    expect(parsePairingLink('not a url')).toBeNull()
  })
})
