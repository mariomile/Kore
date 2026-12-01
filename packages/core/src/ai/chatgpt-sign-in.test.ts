import { afterEach, describe, expect, it, vi } from 'vitest'
import { setBridge } from '../ipc/bridge'
import {
  chatGptAccessToken,
  chatGptModels,
  chatGptSession,
  signInWithChatGpt,
  type ChatGptSignInBrowser,
} from './chatgpt-sign-in'

afterEach(() => setBridge(null))

/** A fake native side: an in-memory keychain and a loopback that answers `redirect`. */
function installBridge(redirect: (authorizeUrl: URL) => string): { opened: URL[] } {
  const secrets = new Map<string, string>()
  const opened: URL[] = []
  setBridge({
    invoke: async (command, args) => {
      switch (command) {
        case 'secret_get':
          return secrets.get(String(args.name)) ?? null
        case 'secret_set':
          secrets.set(String(args.name), String(args.value))
          return null
        case 'secret_delete':
          secrets.delete(String(args.name))
          return null
        case 'oauth_loopback_start':
          return 1455
        case 'oauth_loopback_wait':
          return redirect(opened.at(-1)!)
        default:
          throw new Error(`unexpected command ${command}`)
      }
    },
    listen: async () => () => {},
  })
  return { opened }
}

function tokenFetch(scope: string, calls: URLSearchParams[]): typeof fetch {
  return async (_input, init) => {
    calls.push(new URLSearchParams(String(init?.body)))
    return Response.json({
      access_token: `access-${calls.length}`,
      refresh_token: `refresh-${calls.length}`,
      expires_in: 3600,
      scope,
    })
  }
}

function browser(opened: URL[]): ChatGptSignInBrowser {
  return {
    open: async (url) => {
      opened.push(new URL(url))
    },
    close: async () => {},
  }
}

describe('signInWithChatGpt', () => {
  it('registers, checks state, exchanges the code with PKCE and keeps the session', async () => {
    const { opened } = installBridge(
      (url) => `code=the-code&state=${url.searchParams.get('state')}&client_id=oaiapp_kore`,
    )
    const calls: URLSearchParams[] = []
    const session = await signInWithChatGpt(
      browser(opened),
      tokenFetch('openid offline_access chatgpt.tokens.use.direct', calls),
    )

    const authorize = opened[0]!
    expect(authorize.searchParams.get('client_id')).toBe('dynamic_agent_client')
    expect(authorize.searchParams.get('agent_name_hint')).toBe('Kore')
    expect(authorize.searchParams.get('redirect_uri')).toBe('http://127.0.0.1:1455/auth/callback')
    expect(authorize.searchParams.get('code_challenge_method')).toBe('S256')
    expect(authorize.searchParams.get('ext_agent_host_id')).toMatch(/^urn:uuid:/u)
    expect(calls[0]!.get('grant_type')).toBe('authorization_code')
    expect(calls[0]!.get('client_id')).toBe('oaiapp_kore')
    expect(calls[0]!.get('code_verifier')).toMatch(/^[\w-]{43}$/u)
    expect(session.clientId).toBe('oaiapp_kore')
    expect(await chatGptSession()).toEqual(session)
    expect(await chatGptAccessToken(tokenFetch('', calls))).toBe('access-1')
  })

  it('refuses a redirect whose state does not match, and stores nothing', async () => {
    const { opened } = installBridge(() => 'code=the-code&state=forged&client_id=oaiapp_kore')
    const calls: URLSearchParams[] = []
    await expect(
      signInWithChatGpt(browser(opened), tokenFetch('chatgpt.tokens.use.direct', calls)),
    ).rejects.toThrow(/interrupted/u)
    expect(calls).toHaveLength(0)
    expect(await chatGptSession()).toBeNull()
  })

  it('refreshes once for concurrent callers and keeps the session through an outage', async () => {
    const { opened } = installBridge(
      (url) => `code=c&state=${url.searchParams.get('state')}&client_id=oaiapp_kore`,
    )
    const calls: URLSearchParams[] = []
    await signInWithChatGpt(browser(opened), tokenFetch('chatgpt.tokens.use.direct', calls))
    vi.useFakeTimers({ now: Date.now() + 2 * 60 * 60 * 1000 })
    try {
      const outage: typeof fetch = async () => new Response('', { status: 503 })
      await expect(chatGptAccessToken(outage)).rejects.toThrow(/503/u)
      expect(await chatGptSession()).not.toBeNull()

      const tokens = await Promise.all([
        chatGptAccessToken(tokenFetch('chatgpt.tokens.use.direct', calls)),
        chatGptAccessToken(tokenFetch('chatgpt.tokens.use.direct', calls)),
      ])
      expect(tokens).toEqual(['access-2', 'access-2'])
      expect(calls.filter((call) => call.get('grant_type') === 'refresh_token')).toHaveLength(1)
    } finally {
      vi.useRealTimers()
    }
  })
})

describe('chatGptModels', () => {
  function answering(body: unknown): typeof fetch {
    return async () => await Promise.resolve(new Response(JSON.stringify(body), { status: 200 }))
  }

  it('reads the public list shape and drops hidden models', async () => {
    const models = await chatGptModels(
      'token',
      answering({
        data: [
          { id: 'gpt-a', visibility: 'list' },
          { id: 'gpt-b', visibility: 'hide' },
        ],
      }),
    )
    expect(models).toEqual(['gpt-a'])
  })

  it('reads a slug list and yields nothing for an unknown shape', async () => {
    expect(await chatGptModels('token', answering({ models: [{ slug: 'gpt-c' }] }))).toEqual([
      'gpt-c',
    ])
    expect(await chatGptModels('token', answering({ object: 'list' }))).toEqual([])
  })
})
