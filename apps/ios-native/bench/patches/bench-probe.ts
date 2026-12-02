// LOCAL BENCH ONLY (native-vs-Tauri comparison, apps/ios-native/bench). Never commit to master.
// Mirrors the native prototype's Perf lines: `keystroke` = input event to the
// first turn after the next frame; `note_open` = tap to the first frame that
// shows a different note editor. Lines reach stdout through console.warn
// forwarding (lib/log-forwarding.ts -> log_webview -> tracing).
const now = () => performance.now()
const afterPaint = (cb: () => void) => requestAnimationFrame(() => setTimeout(cb, 0))
const emit = (name: string, ms: number) => console.warn(`[kore-tauri] ${name} ${ms.toFixed(2)}`)

function editorKey(): string | null {
  const pm = document.querySelector('.ProseMirror')
  return pm ? `${(pm as HTMLElement).dataset.kb ?? ''}|${(pm.textContent ?? '').slice(0, 120)}` : null
}

let seq = 0
export function installBenchProbe(): void {
  document.addEventListener('beforeinput', () => {
    const start = now()
    afterPaint(() => emit('keystroke', now() - start))
  }, true)
  document.addEventListener('click', () => {
    const start = now()
    const before = editorKey()
    const id = ++seq
    const observer = new MutationObserver(() => {
      const key = editorKey()
      if (key !== null && key !== before && key.length > 2) {
        observer.disconnect()
        clearTimeout(timer)
        afterPaint(() => emit(`note_open#${id}`, now() - start))
      }
    })
    observer.observe(document.body, { childList: true, subtree: true, characterData: true })
    const timer = setTimeout(() => observer.disconnect(), 8000)
  }, true)
}
