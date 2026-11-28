import { afterEach, describe, expect, it, vi } from 'vitest'
import { LIVE_PROTOCOL, openLiveChannel } from './live-channel'

class FakeSocket extends EventTarget {
  sent: string[] = []
  closed = false
  constructor(
    readonly url: string,
    readonly protocols: string[],
  ) {
    super()
  }
  send(data: string): void {
    this.sent.push(data)
  }
  close(): void {
    this.closed = true
  }
  emit(type: string, data?: string): void {
    this.dispatchEvent(Object.assign(new Event(type), { data }))
  }
}

afterEach(() => {
  vi.useRealTimers()
})

describe('live channel client', () => {
  it('offers the owner key, pulls on open and on each announcement, and reconnects', () => {
    vi.useFakeTimers()
    const sockets: FakeSocket[] = []
    const changes = vi.fn()
    const states: boolean[] = []
    const close = openLiveChannel({
      url: 'https://kore-cloud.mario.workers.dev/',
      ownerKey: 'owner',
      onChange: changes,
      onConnected: (connected) => {
        states.push(connected)
      },
      socket: (url, protocols) => {
        const socket = new FakeSocket(url, protocols)
        sockets.push(socket)
        return socket as unknown as WebSocket
      },
    })
    const first = sockets[0]!
    expect(first.url).toBe('wss://kore-cloud.mario.workers.dev/sync/live')
    expect(first.protocols).toEqual([LIVE_PROTOCOL, 'owner'])
    first.emit('open')
    first.emit('message', '{"seq":4}')
    first.emit('message', 'pong')
    expect(changes).toHaveBeenCalledTimes(2)
    vi.advanceTimersByTime(30_000)
    expect(first.sent).toEqual(['ping'])
    first.emit('close')
    vi.advanceTimersByTime(1_000)
    expect(sockets).toHaveLength(2)
    expect(states).toEqual([true, false])
    close()
    expect(sockets[1]!.closed).toBe(true)
    vi.advanceTimersByTime(60_000)
    expect(sockets).toHaveLength(2)
  })
})
