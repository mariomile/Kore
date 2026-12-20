import { useEffect, useMemo, useRef } from 'react'
import { flushSync } from 'react-dom'
import { getNote, parseNote, readNoteLocal } from '@kore/core'
import { getIsComposing } from '@meowdown/core'
import { usePalette } from '@/components/command-palette/palette-provider'
import { registerKeymap } from '@/editor/keymap'
import { runFocusedEditorHistory } from '@/editor/editor-history'
import { APP_COMMANDS } from '@/lib/commands/app-commands'
import { runCommand } from '@/lib/commands/registry'
import { todayIso } from '@/lib/dates'
import { setMenuCommandDispatch } from '@/lib/native-menu/dispatch'
import { isNativeMenuInstalled } from '@/lib/native-menu/menu'
import { isMacosDesktop } from '@/lib/platform'
import { retryFailedEmbeddings } from '@/lib/semantic'
import type { CommandContext } from '@/lib/commands/types'
import { useAudioMemo } from '@/providers/audio-memo-provider'
import { useChatSession } from '@/providers/chat-provider'
import { useFocusedDailyDate } from '@/providers/focused-daily-provider'
import { useGraph } from '@/providers/graph-provider'
import { useNoteTemplates } from '@/providers/note-templates-provider'
import { useOpenTabs } from '@/providers/open-tabs-provider'
import { useOptionalPanes } from '@/providers/panes-provider'
import { useSettings } from '@/providers/settings-provider'
import { useVaultReplaceDialog } from '@/providers/vault-replace-provider'
import { useShortcuts } from '@/providers/shortcuts-provider'
import { useSidebar } from '@/providers/sidebar-provider'
import { toggleFocusMode } from '@/lib/focus-mode'
import { isDarkResolvedTheme, useTheme } from '@/providers/theme-provider'
import { focusedNotePathForRoute } from './route'
import { useRouter } from './router'

/**
 * App-scope keyboard shortcuts, driven by the command registry (Plan 08): a
 * binding and its behavior are one command definition — the switch statement
 * this file used to hold is gone. Bindings still register through the central
 * keymap registry, the shared collision ledger with editor-scope keys.
 */

const BOUND_COMMANDS = APP_COMMANDS.flatMap((command) =>
  command.keybinding ? [{ binding: command.keybinding, command }] : [],
)

// Registered once at module scope; values are display descriptions.
registerKeymap(
  'app',
  Object.fromEntries(BOUND_COMMANDS.map(({ binding, command }) => [binding, command.title])),
)

const BINDING_TO_ID = new Map(BOUND_COMMANDS.map(({ binding, command }) => [binding, command.id]))
const HISTORY_COMMAND_IDS = new Set(['history.back', 'history.forward'])

// AppKit owns this key equivalent on macOS. Keep it in the registry for
// display, collision detection, and the plain-browser/non-macOS fallback, but
// do not consume its keydown in the webview before the native menu sees it.
const NATIVE_MACOS_MENU_COMMAND_IDS = new Set([
  'sidebar.toggle',
  'note.find',
  'note.findNext',
  'note.findPrevious',
])

const CODE_TO_BINDING_KEY: Record<string, string> = {
  BracketLeft: '[',
  BracketRight: ']',
  // ⌥ rewrites the backslash on macOS (⌥\ types «), and the split keys are ⌥⌘\.
  Backslash: '\\',
}

interface BindingKeyLookup {
  key: string
  shift: boolean
}

function bindingKeyFor(event: KeyboardEvent): string {
  if (!event.altKey && event.key.length === 1) {
    return event.key.toLowerCase()
  }
  const fromCode = CODE_TO_BINDING_KEY[event.code]
  if (fromCode !== undefined) {
    return fromCode
  }
  // Alt rewrites `event.key` on macOS (⌥L reports "Ò"), so alt chords match
  // letters and digits by physical code instead.
  if (event.altKey) {
    const code = /^(?:Key([A-Z])|Digit(\d))$/.exec(event.code)
    if (code !== null) {
      return (code[1] ?? code[2] ?? '').toLowerCase()
    }
  }
  return event.key.toLowerCase()
}

function physicalDigitKeyFor(event: KeyboardEvent): string | null {
  if (event.altKey) {
    return null
  }
  const match = /^Digit(\d)$/.exec(event.code)
  if (match === null) {
    return null
  }
  const digit = match[1]!
  // Some layouts type number-row digits with Shift. Treat that as the same
  // graph-switch shortcut, but don't make US-style Cmd+Shift+@ mean Cmd+2.
  if (event.shiftKey && event.key !== digit) {
    return null
  }
  return digit
}

function addBindingLookup(lookups: BindingKeyLookup[], lookup: BindingKeyLookup): void {
  if (lookups.some((existing) => existing.key === lookup.key && existing.shift === lookup.shift)) {
    return
  }
  lookups.push(lookup)
}

function bindingLookupsFor(event: KeyboardEvent): BindingKeyLookup[] {
  const lookups: BindingKeyLookup[] = []
  addBindingLookup(lookups, { key: bindingKeyFor(event), shift: event.shiftKey })

  const digit = physicalDigitKeyFor(event)
  if (digit !== null) {
    addBindingLookup(lookups, { key: digit, shift: false })
  }

  return lookups
}

function modifierPrefixesFor(event: KeyboardEvent): string[] {
  const alt = event.altKey ? 'Alt-' : ''
  return [
    event.metaKey ? `${alt}Meta-` : null,
    event.ctrlKey ? `${alt}Ctrl-` : null,
    `${alt}Mod-`,
  ].filter((prefix): prefix is string => prefix !== null)
}

function idForKeyDown(event: KeyboardEvent): string | null {
  if ((!event.metaKey && !event.ctrlKey) || event.repeat) {
    return null // held keys must not spam navigations (e.g. a stack of new notes)
  }
  for (const { key, shift: shifted } of bindingLookupsFor(event)) {
    const shift = shifted ? 'Shift-' : ''
    for (const prefix of modifierPrefixesFor(event)) {
      // Alt participates in the lookup rather than being rejected, so
      // `Alt-Mod-l` can bind while an alt chord still never fires a plain
      // `Mod-` command.
      const candidate = `${prefix}${shift}${key}`
      const id = BINDING_TO_ID.get(candidate)
      if (id !== undefined) {
        return id
      }
    }
  }
  return null
}

function isNativeMacosMenuCommand(commandId: string): boolean {
  return isMacosDesktop && isNativeMenuInstalled() && NATIVE_MACOS_MENU_COMMAND_IDS.has(commandId)
}

/**
 * Install the app-level shortcut listener and build the {@link CommandContext}
 * commands run with. Mount once inside the router + palette providers; the
 * returned context is also what the palette itself runs commands through, and
 * the native menu's command items dispatch into the same guard path while
 * mounted (`setMenuCommandDispatch`).
 */
export function useAppShortcuts(): CommandContext {
  const { route, navigate, back, forward, clearScrollState } = useRouter()
  const focusedDailyDate = useFocusedDailyDate()
  const { resolvedTheme, setTheme } = useTheme()
  const { graph, recents, openRecent } = useGraph()
  const { openPalette, open: paletteOpen } = usePalette()
  const { openShortcuts, closeShortcuts, open: shortcutsOpen } = useShortcuts()
  const { openVaultReplace, open: vaultReplaceOpen } = useVaultReplaceDialog()
  const {
    openTemplatePicker,
    openTemplateCreate,
    pickerOpen: templatePickerOpen,
    createOpen: templateCreateOpen,
  } = useNoteTemplates()
  const { toggleSidebar, toggleContextSidebar } = useSidebar()
  const { toggle: toggleAudioMemo } = useAudioMemo()
  const { newChat, setDraft: setChatDraft } = useChatSession()
  const { updateSettings } = useSettings()
  // Safe no-op defaults outside OpenTabsProvider (secondary windows, tests).
  const openTabs = useOpenTabs()
  // Find lives in each pane, so the window's ⌘F/⌘G resolve the active pane's
  // session at call time rather than binding one provider's actions.
  const panes = useOptionalPanes()
  // The getter, not the whole model: it reads the active pane through a ref,
  // so it is stable and a pane switch does not rebuild the command context.
  const activeFindActions = panes?.activeFindActions ?? null
  // The whole panes model, read through a ref so pane.close/focusLeft/Right
  // stay stable closures: the memo below never depends on `panes` directly.
  const panesRef = useRef(panes)

  // Modal surfaces suppress app commands: nothing may navigate behind the
  // palette, the template dialogs, or Replace-in-vault (which could be
  // mid-scan or, worse, mid-write). One ref covers every "open → refuse"
  // modal; a ref rather than state keeps the listener stable across
  // open/close renders.
  const blockingModalOpenRef = useRef(
    paletteOpen || templatePickerOpen || templateCreateOpen || vaultReplaceOpen,
  )

  // The ⌘/ cheat-sheet is the one modal with behaviour beyond "refuse":
  // the command that opened it closes it again, so it keeps its own ref.
  const shortcutsOpenRef = useRef(shortcutsOpen)

  // Read at run time, not captured: a command can fire long after the render
  // that created the context (palette open across an index rebuild, etc.).
  const generationRef = useRef<number | null>(graph?.generation ?? null)
  const graphRootRef = useRef<string | null>(graph?.root ?? null)
  const recentsRef = useRef(recents)
  const openRecentRef = useRef(openRecent)
  const routeRef = useRef(route)
  const focusedDailyDateRef = useRef(focusedDailyDate)
  useEffect(() => {
    blockingModalOpenRef.current =
      paletteOpen || templatePickerOpen || templateCreateOpen || vaultReplaceOpen
    shortcutsOpenRef.current = shortcutsOpen
    generationRef.current = graph?.generation ?? null
    graphRootRef.current = graph?.root ?? null
    recentsRef.current = recents
    openRecentRef.current = openRecent
    routeRef.current = route
    focusedDailyDateRef.current = focusedDailyDate
    panesRef.current = panes
  })

  const context = useMemo<CommandContext>(
    () => ({
      navigate,
      route: () => routeRef.current,
      // Resolve through the focused stream day so a note-scoped command targets
      // the same day the context sidebar shows (see `effectiveDailyDate`); off
      // the daily views it falls back to the routed note.
      notePath: () =>
        focusedNotePathForRoute(routeRef.current, todayIso(), focusedDailyDateRef.current),
      back,
      forward,
      undo: () =>
        runFocusedEditorHistory(
          focusedNotePathForRoute(routeRef.current, todayIso(), focusedDailyDateRef.current),
          'undo',
        ),
      redo: () =>
        runFocusedEditorHistory(
          focusedNotePathForRoute(routeRef.current, todayIso(), focusedDailyDateRef.current),
          'redo',
        ),
      clearScrollState,
      toggleTheme: () => setTheme(isDarkResolvedTheme(resolvedTheme) ? 'light' : 'dark'),
      toggleSidebar,
      toggleContextSidebar,
      toggleFocusMode,
      newChat,
      openNoteFind: () => {
        activeFindActions?.()?.openForPath(
          focusedNotePathForRoute(routeRef.current, todayIso(), focusedDailyDateRef.current),
        )
      },
      findNextInNote: () => {
        activeFindActions?.()?.next()
      },
      findPreviousInNote: () => {
        activeFindActions?.()?.previous()
      },
      switchGraph: (index) => {
        const recent = recentsRef.current[index]
        if (recent === undefined || recent.root === graphRootRef.current) {
          return
        }
        void openRecentRef.current(recent.root)
      },
      toggleAudioMemo,
      generation: () => generationRef.current,
      graphRoot: () => graphRootRef.current,
      openPalette,
      openShortcuts,
      openVaultReplace,
      openTemplatePicker,
      openTemplateCreate,
      enableSemanticSearch: () => {
        updateSettings({ semanticSearchEnabled: true })
        // EmbeddingsSync loads an untouched runtime; a `failed` one only
        // retries on an explicit action like this command.
        void retryFailedEmbeddings()
      },
      summarizeNote: () => {
        const path = focusedNotePathForRoute(
          routeRef.current,
          todayIso(),
          focusedDailyDateRef.current,
        )
        if (path === null) {
          return
        }
        void (async () => {
          // Live flag, fail closed: the index can lag a just-saved `private: true`.
          const local = await readNoteLocal(path).catch(() => null)
          if (local === null || local.kind !== 'content') {
            return
          }
          if (parseNote({ path, source: local.content }).frontmatter.private) {
            return
          }
          const note = await getNote(path).catch(() => undefined)
          // A daily note's wiki target is its date; a regular note's is its
          // title. Private notes are hard-blocked from AI, so don't draft.
          if (note === undefined) {
            return
          }
          const target = note.dailyDate ?? note.title
          if (target === '') {
            return
          }
          setChatDraft(`Summarize [[${target}]]`)
          navigate({ kind: 'chat' })
        })()
      },
      nextTab: openTabs.nextTab,
      previousTab: openTabs.previousTab,
      closeActiveTab: openTabs.closeActiveTab,
      closePane: () => {
        const current = panesRef.current
        current?.closePane(current.activePane.id)
      },
      focusPane: (target) => {
        panesRef.current?.focusPane(target)
      },
      splitPane: (side) => {
        const current = panesRef.current
        current?.splitPane(current.activePane.id, side)
      },
      zoomPane: () => {
        const current = panesRef.current
        current?.toggleZoom(current.activePane.id)
      },
    }),
    [
      navigate,
      back,
      forward,
      clearScrollState,
      resolvedTheme,
      setTheme,
      openPalette,
      openShortcuts,
      openVaultReplace,
      openTemplatePicker,
      openTemplateCreate,
      toggleSidebar,
      toggleContextSidebar,
      newChat,
      setChatDraft,
      activeFindActions,
      toggleAudioMemo,
      updateSettings,
      openTabs.nextTab,
      openTabs.previousTab,
      openTabs.closeActiveTab,
    ],
  )

  useEffect(() => {
    // The one guarded entry point for app commands, shared by keystrokes and
    // native menu activations. Returns whether the command was handled.
    function triggerCommand(id: string): boolean {
      if (blockingModalOpenRef.current) {
        return false // a modal owns the screen; Esc closes it, then commands resume
      }
      if (shortcutsOpenRef.current) {
        // The cheat-sheet is modal too: nothing may navigate behind it, but
        // the command that opened it closes it again.
        if (id === 'shortcuts.show') {
          closeShortcuts()
          return true
        }
        return false
      }
      if (id === 'palette.open') {
        // Commit the focus handoff before native/menu dispatch returns, so
        // another key cannot reach the note editor while React is still queued.
        flushSync(() => {
          void runCommand(id, context)
        })
      } else {
        void runCommand(id, context)
      }
      return true
    }

    function onHistoryKeyDownCapture(event: KeyboardEvent) {
      if (getIsComposing()) {
        return
      }
      const id = idForKeyDown(event)
      if (id === null || isNativeMacosMenuCommand(id) || !HISTORY_COMMAND_IDS.has(id)) {
        return
      }
      if (triggerCommand(id)) {
        // History navigation is app chrome, so it wins even when the focused
        // editor would otherwise consume the bracket chord while bubbling.
        event.preventDefault()
      }
    }

    function onKeyDown(event: KeyboardEvent) {
      if (getIsComposing()) {
        return
      }
      if (event.defaultPrevented) {
        // The focused editor gets first refusal. meowdown's `Mod-k` consumes the
        // keydown (preventDefault) only when it turns a selection or the link at
        // the caret into a link; the palette must not also open. When the editor
        // has nothing to do it leaves the event alone and `Mod-k` falls through.
        return
      }
      const id = idForKeyDown(event)
      if (id === null || isNativeMacosMenuCommand(id)) {
        return
      }
      if (triggerCommand(id)) {
        // Also keeps the native menu's matching accelerator from firing the
        // same command again: the webview consumes the key equivalent.
        event.preventDefault()
      }
    }

    setMenuCommandDispatch(triggerCommand)
    window.addEventListener('keydown', onHistoryKeyDownCapture, { capture: true })
    window.addEventListener('keydown', onKeyDown)
    return () => {
      setMenuCommandDispatch(null)
      window.removeEventListener('keydown', onHistoryKeyDownCapture, true)
      window.removeEventListener('keydown', onKeyDown)
    }
  }, [context, closeShortcuts])

  return context
}
