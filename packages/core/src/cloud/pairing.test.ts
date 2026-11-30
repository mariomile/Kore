import { describe, expect, it } from 'vitest'
import { KoreCloud } from './client'
import { pairingLink, parsePairingLink } from './pairing'

const query = (url: string, code: string) => `kore://pair?${new URLSearchParams({ url, code })}`

const invite = {
  url: 'https://kore-cloud.me.workers.dev',
  code: 'ab'.repeat(24),
}

describe('pairing links', () => {
  it('round-trips an invite', () => {
    expect(parsePairingLink(pairingLink(invite))).toEqual(invite)
  })

  it('refuses links that are not a Kore Cloud invite', () => {
    expect(parsePairingLink('kore://today')).toBeNull()
    expect(parsePairingLink('https://pair?url=x&code=y')).toBeNull()
    expect(parsePairingLink(query('http://kore.example', invite.code))).toBeNull()
    expect(parsePairingLink(query('https://u:p@kore.example', invite.code))).toBeNull()
    expect(parsePairingLink(query(invite.url, 'not-hex'))).toBeNull()
    expect(parsePairingLink('not a url')).toBeNull()
  })

  it('accepts a local http Worker only when asked to', () => {
    const local = query('http://127.0.0.1:8787', invite.code)
    expect(parsePairingLink(local)).toBeNull()
    expect(parsePairingLink(local, { allowLoopback: true })).toEqual({
      url: 'http://127.0.0.1:8787',
      code: invite.code,
    })
    expect(
      parsePairingLink(query('http://localhost:8787', invite.code), { allowLoopback: true }),
    ).not.toBeNull()
    expect(
      parsePairingLink(query('http://kore.example', invite.code), { allowLoopback: true }),
    ).toBeNull()
  })
})

describe('claiming a pairing code', () => {
  it('says in plain words when the Worker does not answer', async () => {
    const offline = () => Promise.reject(new TypeError('error sending request for url'))
    await expect(
      KoreCloud.claim(invite.url, { code: invite.code, name: 'iPhone', kind: 'iphone' }, offline),
    ).rejects.toThrow('Kore Cloud didn’t answer at kore-cloud.me.workers.dev')
  })
})
