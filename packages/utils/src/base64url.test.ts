import { describe, expect, it } from 'vitest'
import { base64Url, randomBase64Url } from './base64url'

describe('base64Url', () => {
  it('uses the URL alphabet without padding', () => {
    expect(base64Url(new Uint8Array([0xfb, 0xff, 0xbf]))).toBe('-_-_')
    expect(base64Url(new Uint8Array([1]))).toBe('AQ')
    expect(base64Url(new Uint8Array())).toBe('')
  })

  it('makes 43 characters from 32 random bytes', () => {
    const token = randomBase64Url()
    expect(token).toMatch(/^[\w-]{43}$/)
    expect(randomBase64Url()).not.toBe(token)
  })
})
