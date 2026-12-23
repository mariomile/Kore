import { APP_NAME } from '@/lib/app-name'
import { toast } from '@/components/ui/toast'
import type { UpdateController, UpdateState } from '@/lib/update-controller'

const UPDATE_TOAST_ID = 'kore-update'
// `timeout: 0` disables Base UI's auto-dismiss: an update prompt waits for the
// user. `dismissible: false` hides the close button and disables swipe (see
// `ToastData` in `ui/toast.tsx`) — only for a download the user started.
const PERSISTENT = { timeout: 0 }

function runToastAction(action: () => Promise<void>): void {
  void action().catch((error: unknown) => {
    console.error('update toast action failed:', error)
  })
}

function showUpdateToast(state: UpdateState, controller: UpdateController): void {
  switch (state.phase) {
    case 'available':
      if (state.dismissed) {
        toast.close(UPDATE_TOAST_ID)
        break
      }
      toast.add({
        id: UPDATE_TOAST_ID,
        title: 'Update available',
        description: `${APP_NAME} ${state.version} is ready to install.`,
        // `add()` with an existing id merges into the current toast, so this
        // phase clears any stale type (e.g. a lingering spinner) explicitly.
        type: undefined,
        ...PERSISTENT,
        data: { dismissible: true },
        // The × and a swipe put this version off for the run; a programmatic
        // close only happens once the prompt no longer applies, where
        // `dismiss` does nothing.
        onClose: controller.dismiss,
        actionProps: {
          children: 'Install',
          onClick: () => runToastAction(controller.install),
        },
      })
      break
    case 'downloading':
      // A background install stays out of sight until it has landed.
      if (state.silent) {
        toast.close(UPDATE_TOAST_ID)
        break
      }
      toast.add({
        id: UPDATE_TOAST_ID,
        title: 'Downloading update',
        description: state.percent !== null ? `${state.percent}%` : 'Preparing…',
        type: 'loading',
        ...PERSISTENT,
        data: { dismissible: false },
        onClose: undefined,
        // Same merge semantics: without this the "Install" action from the
        // `available` phase would linger as a clickable control over the
        // download progress.
        actionProps: undefined,
      })
      break
    case 'ready':
      if (state.dismissed) {
        toast.close(UPDATE_TOAST_ID)
        break
      }
      // Installed on disk: the next launch opens it, so this is an offer to
      // switch now, never a step the user owes.
      toast.add({
        id: UPDATE_TOAST_ID,
        title: 'Update installed',
        description: `${APP_NAME} ${state.version} opens on next launch.`,
        type: 'success',
        ...PERSISTENT,
        data: { dismissible: true },
        onClose: controller.dismiss,
        actionProps: {
          children: 'Restart now',
          onClick: () => runToastAction(controller.restart),
        },
      })
      break
    case 'error':
      if (state.during === 'install') {
        toast.add({
          id: UPDATE_TOAST_ID,
          title: 'Update failed',
          description: state.message,
          type: 'error',
          ...PERSISTENT,
          data: { dismissible: true },
          onClose: undefined,
          actionProps: {
            children: 'Retry install',
            onClick: () => runToastAction(controller.install),
          },
        })
      } else {
        toast.close(UPDATE_TOAST_ID)
      }
      break
    default:
      toast.close(UPDATE_TOAST_ID)
      break
  }
}

/**
 * Mirrors the auto-update lifecycle into the global toast surface (Plan 15).
 * A plain controller subscriber: the toast calls run inside the controller's
 * own transitions (check results, download progress callbacks), not in a React
 * render cycle. Returns a detach.
 */
export function attachUpdateToasts(controller: UpdateController): () => void {
  const sync = (): void => showUpdateToast(controller.getState(), controller)
  sync()
  return controller.subscribe(sync)
}
