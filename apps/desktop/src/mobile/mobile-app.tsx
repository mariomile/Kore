import { useEffect, useLayoutEffect, type ReactElement } from 'react'
import { installBackgroundFlush } from '@/lib/background-flush'
import { releaseBootSplash } from '@/lib/boot-splash'
import { MobileAudioMemoProvider } from '@/mobile/audio-memo-provider'
import { MobileErrorBoundary } from '@/mobile/mobile-error-boundary'
import { NativeMoveScreen } from '@/mobile/native-move-screen'
import { MobileOnboardingScreen } from '@/mobile/onboarding-screen'
import { MobileShell } from '@/mobile/mobile-shell'
import { MobileStatusLayer } from '@/mobile/status-layer'
import { RecordingDrawer } from '@/mobile/recording-drawer'
import { useICloudRefresh } from '@/mobile/use-icloud-refresh'
import {
  useKeyboardCaretReveal,
  useKeyboardFieldReveal,
  useKeyboardHeightVar,
} from '@/mobile/use-keyboard'
import { useNativeMove } from '@/mobile/use-native-move'
import { useTaskCheckboxHaptics } from '@/mobile/use-task-haptics'
import { CaptureProvider } from '@/providers/capture-provider'
import { CloudSyncProvider } from '@/providers/cloud-sync-provider'
import { ConnectorSyncProvider } from '@/providers/connector-sync-provider'
import { ChatProvider } from '@/providers/chat-provider'
import { useGraph } from '@/providers/graph-provider'
import { SyncProvider } from '@/providers/sync-provider'
import { RouterProvider } from '@/routing/router'
import { DailyWidgetSync } from '@/mobile/daily-widget-sync'
import { KoreCloudPairing } from '@/mobile/kore-cloud-pairing'
import { AppBootScreen } from '@/components/app-boot-screen'
import { EmbeddingsSync } from '@/components/embeddings-sync'

/**
 * Mobile root component (Plan 19): the graph provider bootstraps the fixed
 * `Documents/` root automatically, so there is no chooser — just a loading
 * gate into the route switch. `choosing` only happens when that open failed
 * (the provider parks there with its error), so it renders as an error state.
 *
 * The router mounts per graph exactly as on desktop; `MobileScreen` renders
 * the current route (daily spine, note pages), so wiki-link and date-link
 * taps navigate for real. The keyboard-height mirror lives here so every
 * screen inherits `--keyboard-height`; the field/caret reveals and the
 * checkbox-haptic listener mount here so they cover every screen's inputs.
 */
export function MobileApp(): ReactElement {
  const { status, graph, error, needsOnboarding } = useGraph()
  const open = status === 'ready' ? graph : null
  const move = useNativeMove(open)
  const moveScreen = open !== null || move.screen?.phase === 'moved' ? move.screen : null
  useKeyboardHeightVar()
  useKeyboardFieldReveal()
  useKeyboardCaretReveal()
  useTaskCheckboxHaptics()
  // iCloud graphs have an out-of-process writer (the OS syncing files in):
  // nudge downloads + re-reconcile on resume. Inert for local/git graphs.
  useICloudRefresh()

  // Flush-on-background (Plan 19, decision 6): iOS may suspend or kill the
  // process soon after backgrounding, so every hide lands dirty note buffers
  // and settings, then makes a local backup commit. Installed unconditionally
  // (each flush is a no-op with nothing open) — the mobile leg of desktop's
  // quit-flush.
  useEffect(() => {
    return installBackgroundFlush()
  }, [])

  // Hand the first real screen over from index.html's boot splash, which
  // picks up from the native launch screen: the shell waits briefly for its
  // first editor (the daily note); onboarding and the error state show at
  // once.
  const splashRelease = move.deciding
    ? null
    : moveScreen !== null || needsOnboarding || status === 'choosing'
      ? 'screen'
      : open !== null
        ? 'shell'
        : null
  useLayoutEffect(() => {
    if (splashRelease !== null) {
      releaseBootSplash(splashRelease)
    }
  }, [splashRelease])

  if (move.deciding) {
    return <AppBootScreen />
  }

  // Instead of the workspace, not over it: while the notes move (and after)
  // nothing here may sync them or let them be edited.
  if (moveScreen !== null) {
    return (
      <NativeMoveScreen
        state={moveScreen}
        onOpenNative={move.openNative}
        onRetry={move.retry}
        onStay={move.stay}
      />
    )
  }

  if (open !== null) {
    return (
      <MobileErrorBoundary>
        <RouterProvider key={open.root}>
          {/* Same engine, contracts, and triggers as desktop (Plan 12) — the
              controller owns resume/edit/online; mobile adds only the
              plain-language status pill (step 10). */}
          <SyncProvider graph={open}>
            {/* Kore Cloud (Plan 34): instant two-way sync once this phone
                joined with the Mac's pairing code, alongside GitHub. */}
            <CloudSyncProvider graph={open}>
              {/* Link capture (Plan 11, iOS share extension): relay the App
                Group inbox + drain on launch and on every resume. */}
              <CaptureProvider graph={open}>
                {/* Same chat session engine as desktop (Plan 23): the
                  conversation and composer draft live here so the Chat tab
                  survives tab switches. */}
                {/* Readwise, Granola …: same loop as desktop, resumed on foreground. */}
                <ConnectorSyncProvider graph={open}>
                  <ChatProvider graph={open}>
                    {/* Native recording over the shared capture pipeline — the
                    mobile leg of desktop's audio memos. Mounted here so the
                    queue, the reconciler, and the orphan scan survive tab
                    switches. */}
                    <MobileAudioMemoProvider graph={open}>
                      <MobileShell />
                      <MobileStatusLayer />
                      <DailyWidgetSync graph={open} />
                      {/* Semantic search (Plan 09), the same sync as the Mac's;
                      it pauses while the app is off screen. */}
                      <EmbeddingsSync />
                      {/* Mounted beside the shell (not inside the daily screen)
                      so a live recording's sheet survives tab switches. */}
                      <RecordingDrawer />
                      <KoreCloudPairing graph={open} />
                    </MobileAudioMemoProvider>
                  </ChatProvider>
                </ConnectorSyncProvider>
              </CaptureProvider>
            </CloudSyncProvider>
          </SyncProvider>
        </RouterProvider>
      </MobileErrorBoundary>
    )
  }

  // First run: the provider derived the fixed root but deferred opening it
  // until the user chooses how to start (Plan 19, step 6). Checked before the
  // 'choosing' error branch — onboarding parks at 'choosing' deliberately.
  if (needsOnboarding) {
    return <MobileOnboardingScreen />
  }

  if (status === 'choosing') {
    return (
      <div className="flex h-dvh w-screen flex-col items-center justify-center gap-2 px-8 text-center">
        <p className="text-sm font-medium">Couldn’t open your notes</p>
        <p className="text-sm text-text-muted">{error ?? 'Unknown error'}</p>
      </div>
    )
  }

  // 'loading' | 'opening': the same breathing mark as desktop. It sits under
  // index.html's boot splash, which only lifts once a real screen is ready.
  return <AppBootScreen />
}
