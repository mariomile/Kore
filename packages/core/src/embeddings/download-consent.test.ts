import { afterEach, describe, expect, it, vi } from 'vitest'
import { setBridge } from '../ipc/bridge'
import { needsModelDownloadConsent } from './download-consent'

afterEach(() => setBridge(null))

function installBridge(downloaded: boolean, expensive: boolean): string[] {
  const commands: string[] = []
  setBridge({
    invoke: vi.fn(async (command: string) => {
      commands.push(command)
      if (command === 'embed_model_downloaded') {
        return downloaded
      }
      if (command === 'network_is_expensive') {
        return expensive
      }
      throw new Error(`unexpected command ${command}`)
    }),
    listen: async () => () => {},
  })
  return commands
}

describe('needsModelDownloadConsent', () => {
  it('asks before downloading over a metered network', async () => {
    installBridge(false, true)
    await expect(needsModelDownloadConsent()).resolves.toBe(true)
  })

  it('downloads without asking on an unmetered network', async () => {
    installBridge(false, false)
    await expect(needsModelDownloadConsent()).resolves.toBe(false)
  })

  it('never asks for a model already on disk, without probing the network', async () => {
    const commands = installBridge(true, true)
    await expect(needsModelDownloadConsent()).resolves.toBe(false)
    expect(commands).toEqual(['embed_model_downloaded'])
  })
})
