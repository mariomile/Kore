import { afterEach, describe, expect, it, vi } from 'vitest'
import type { UpdateController, UpdateState } from '@/lib/update-controller'
import type { MockToastAddOptions } from '@/test-utils/toast'
import { attachUpdateToasts } from './update-toasts'

const toast = vi.hoisted(() => ({
  add: vi.fn<(options: MockToastAddOptions) => string>(),
  close: vi.fn(),
}))

vi.mock('@/components/ui/toast', () => ({ toast }))

function createFakeController(): {
  controller: UpdateController
  setState: (next: UpdateState) => void
} {
  let state: UpdateState = { phase: 'idle' }
  const listeners = new Set<() => void>()
  const controller: UpdateController = {
    getState: () => state,
    subscribe: (listener) => {
      listeners.add(listener)
      return () => {
        listeners.delete(listener)
      }
    },
    start: vi.fn(),
    checkNow: vi.fn(async () => {}),
    install: vi.fn(async () => {}),
    installInBackground: vi.fn(async () => {}),
    restart: vi.fn(async () => {}),
    dismiss: vi.fn(),
    dispose: vi.fn(),
  }
  return {
    controller,
    setState: (next) => {
      state = next
      for (const listener of listeners) {
        listener()
      }
    },
  }
}

afterEach(() => {
  toast.add.mockClear()
  toast.close.mockClear()
})

describe('attachUpdateToasts', () => {
  it('shows an install action when an update is available', () => {
    const { controller, setState } = createFakeController()
    attachUpdateToasts(controller)

    setState({ phase: 'available', version: '1.2.3', dismissed: false })

    expect(toast.add).toHaveBeenCalledWith(
      expect.objectContaining({
        id: 'kore-update',
        title: 'Update available',
        description: 'Kore T 1.2.3 is ready to install.',
        timeout: 0,
        data: { dismissible: true },
        actionProps: expect.objectContaining({ children: 'Install' }),
      }),
    )

    const options = toast.add.mock.lastCall?.[0]
    options?.actionProps?.onClick()
    expect(controller.install).toHaveBeenCalledTimes(1)
    // Closing the prompt puts the version off for the run.
    options?.onClose?.()
    expect(controller.dismiss).toHaveBeenCalledTimes(1)
  })

  it('updates the same toast while downloading and when ready', () => {
    const { controller, setState } = createFakeController()
    attachUpdateToasts(controller)
    expect(toast.close).toHaveBeenCalledWith('kore-update')

    setState({ phase: 'available', version: '1.2.3', dismissed: false })
    setState({ phase: 'downloading', version: '1.2.3', percent: 42, silent: false })
    expect(toast.add).toHaveBeenLastCalledWith(
      expect.objectContaining({
        id: 'kore-update',
        title: 'Downloading update',
        description: '42%',
        type: 'loading',
      }),
    )

    // The downloading toast must explicitly clear the action: `add()` merges
    // options into the same-id toast, so without this the "Install" button
    // from the `available` phase would linger as a clickable control.
    const downloadingOptions = toast.add.mock.lastCall?.[0]
    expect(Object.hasOwn(downloadingOptions ?? {}, 'actionProps')).toBe(true)
    expect(downloadingOptions?.actionProps).toBeUndefined()

    setState({ phase: 'ready', version: '1.2.3', dismissed: false })
    expect(toast.add).toHaveBeenLastCalledWith(
      expect.objectContaining({
        id: 'kore-update',
        title: 'Update installed',
        description: 'Kore T 1.2.3 opens on next launch.',
        type: 'success',
        data: { dismissible: true },
        actionProps: expect.objectContaining({ children: 'Restart now' }),
      }),
    )
    toast.add.mock.lastCall?.[0]?.actionProps?.onClick()
    expect(controller.restart).toHaveBeenCalledTimes(1)
  })

  it('a background install stays out of sight until it has landed', () => {
    const { controller, setState } = createFakeController()
    attachUpdateToasts(controller)

    setState({ phase: 'downloading', version: '1.2.3', percent: 42, silent: true })
    expect(toast.add).not.toHaveBeenCalled()

    setState({ phase: 'ready', version: '1.2.3', dismissed: false })
    expect(toast.add).toHaveBeenLastCalledWith(
      expect.objectContaining({ title: 'Update installed' }),
    )
  })

  it('a dismissed prompt closes and stays closed', () => {
    const { controller, setState } = createFakeController()
    attachUpdateToasts(controller)
    toast.close.mockClear()

    setState({ phase: 'ready', version: '1.2.3', dismissed: true })
    setState({ phase: 'available', version: '1.2.4', dismissed: true })
    expect(toast.add).not.toHaveBeenCalled()
    expect(toast.close).toHaveBeenCalledTimes(2)
  })

  it('surfaces install errors but ignores check-only failures', () => {
    const { controller, setState } = createFakeController()
    attachUpdateToasts(controller)

    setState({ phase: 'error', message: 'offline', during: 'check' })
    expect(toast.close).toHaveBeenCalledWith('kore-update')
    expect(toast.add).not.toHaveBeenCalled()

    setState({ phase: 'error', message: 'signature failed', during: 'install' })
    expect(toast.add).toHaveBeenCalledWith(
      expect.objectContaining({
        id: 'kore-update',
        title: 'Update failed',
        description: 'signature failed',
        type: 'error',
        actionProps: expect.objectContaining({ children: 'Retry install' }),
      }),
    )
  })

  it('stops mirroring after detach', () => {
    const { controller, setState } = createFakeController()
    const detach = attachUpdateToasts(controller)
    detach()

    setState({ phase: 'available', version: '1.2.3', dismissed: false })
    expect(toast.add).not.toHaveBeenCalled()
  })
})
