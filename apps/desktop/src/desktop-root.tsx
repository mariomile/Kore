import { useEffect, type ReactElement } from 'react'
import { subscribeNoteMoved } from '@kore/core'
import { App } from '@/app'
import { QuickCaptureRoot } from '@/components/quick-capture-root'
import { followHealedMove } from '@/editor/move-note'
import { attachOperationToasts } from '@/components/operation-toasts'
import { Toaster } from '@/components/ui/toast'
import { WindowDragRegion } from '@/components/window-drag-region'
import { useUpdateAnnouncement } from '@/components/whats-new/use-update-announcement'
import { WhatsNewDialog } from '@/components/whats-new/whats-new-dialog'
import { TooltipProvider } from '@/components/ui/tooltip'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { useMainWindowEffect } from '@/hooks/use-main-window-effect'
import { startDeepLinkListener } from '@/lib/deep-links/intake'
import { isNativeShell } from '@/lib/platform'
import { trackSubscriptions } from '@/lib/subscriptions'
import { isQuickCaptureWindow } from '@/lib/windows/window-role'
import { GraphProvider } from '@/providers/graph-provider'
import { SidebarWidthEffect } from '@/providers/sidebar-width'
import { UpdateProvider } from '@/providers/update-provider'

/**
 * The desktop surface tree (split out of `main.tsx` by the Plan 19 platform
 * gate): auto-update checks, the titlebar drag region, and the graph
 * chooser/workspace app — none of which exist on mobile. The global-shortcut
 * bar is a separate tree so it never boots graph singletons.
 */
export function DesktopRoot(): ReactElement {
  if (isQuickCaptureWindow()) {
    return (
      <TooltipProvider>
        <QuickCaptureRoot />
        <Toaster />
      </TooltipProvider>
    )
  }
  return <DesktopAppRoot />
}

function DesktopAppRoot(): ReactElement {
  const bridgeReady = useBridgeReady()
  // Deep-link intake starts with the surface, not the workspace: a
  // `kore://` URL that launched the app (or arrived on the graph chooser)
  // buffers in `intake.ts` until a graph opens. Browser dev has no plugin.
  // Main window only: the plugin's event stream reaches every webview, and a
  // ⌘-clicked note window must not also navigate itself on OS-delivered URLs
  // (in-note `kore://` clicks still work — `dispatchDeepLink` and the
  // handler are per-webview state).
  useMainWindowEffect(() => {
    if (!isNativeShell()) {
      return
    }
    startDeepLinkListener().catch((cause: unknown) => {
      console.error('deep link listener failed to start:', cause)
    })
  }, [])

  // Renames commit in whichever window drove them (a title edit works in
  // note windows too) and broadcast on `note:moved` — EVERY window follows,
  // or its open sessions and router history keep the dead path. The origin
  // window also followed in-process; the echo is idempotent (the session no
  // longer matches `from`, and re-routing an absent entry is a no-op).
  useEffect(() => {
    if (!bridgeReady) {
      return
    }
    const subscriptions = trackSubscriptions()
    void subscriptions.add(subscribeNoteMoved(followHealedMove))
    return () => {
      subscriptions.disposeAll()
    }
  }, [bridgeReady])

  // Every desktop window mirrors its own operations store into toasts (the
  // store is per-webview, matching the per-window mount this replaces). The
  // effect only ties the subscription to the window's lifetime; the toast
  // calls themselves run inside the store mutations that report the work.
  useEffect(() => attachOperationToasts(), [])

  // Once per launch, after an update: "Kore updated to X" with What's new.
  useUpdateAnnouncement()

  return (
    <UpdateProvider>
      <GraphProvider>
        <TooltipProvider>
          <SidebarWidthEffect />
          <WindowDragRegion />
          <App />
          <WhatsNewDialog />
          <Toaster />
        </TooltipProvider>
      </GraphProvider>
    </UpdateProvider>
  )
}
