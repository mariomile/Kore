// What a live page finds before its own first line runs: `kore`, the only
// way out of the page, and a base style in Kore's colours and type. The page
// has no network; `kore` answers plain data from the notes its mark names
// (LivePages/LivePageDoor.swift).
;(() => {
  const post = (question) => window.webkit.messageHandlers.kore.postMessage(JSON.stringify(question))

  class KoreError extends Error {
    constructor({ code, name, message }) {
      super(message)
      this.name = 'KoreError'
      this.code = code
      this.missing = code === 'missing' ? name : undefined
    }
  }

  const ask = async (question) => {
    const answer = JSON.parse(await post(question))
    if (answer.error) throw new KoreError(answer.error)
    return answer
  }

  const pad = (number) => String(number).padStart(2, '0')
  const kore = {
    notes: (question) => ask({ ...question, ask: 'notes' }),
    mentions: (question) => ask({ ...question, ask: 'mentions' }),
    tasks: (question) => ask({ ...question, ask: 'tasks' }),
    // The page in a few words and its first rows, each time it draws: what
    // its card in the chat shows.
    summary: (text, rows = []) => ask({ ask: 'summary', text, rows }),
    // `{ beside: true }` when the note shows next to the page. `follow` moves
    // that note to another place, and does nothing once it is closed.
    open: (id, at = 0, { follow = false } = {}) => ask({ ask: 'open', id, at, follow }),
    // Leaves a task done, or open: `true` when its note changed. Only from a
    // tap or a key, one change each, and once the person lets the page act.
    tick: async (task, done = true) => (await ask({ ask: 'tick', task, done })).changed,
    // Kore's own menu of a property's values, where the tap was: `true` when
    // the person picked another one.
    choose: async (note, property) => (await ask({ ask: 'choose', note, property })).changed,
    // The person lets the page change what its mark names. While this is
    // false it draws no button that would; when it turns, `onchange` runs.
    acts: false,
    // Notes the page reads changed, or the day did: ask again.
    onchange: null,
    // The note open beside the page was closed.
    onclose: null,
    get today() {
      const now = new Date()
      return `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}`
    },
  }
  Object.defineProperty(window, 'kore', { value: Object.seal(kore) })

  // An error the page does not handle is Kore's to show, never a blank page.
  const failed = (error, line) => {
    const message = String((error && error.message) || error || 'Unknown error').slice(0, 300)
    post({ ask: 'failed', message, refusal: error instanceof KoreError, line: line || 0 }).catch(() => {})
  }
  addEventListener('error', (event) => failed(event.error || event.message, event.lineno))
  addEventListener('unhandledrejection', (event) => failed(event.reason))
  for (const name of ['change', 'close']) {
    addEventListener(`kore-${name}`, async () => {
      try {
        await kore[`on${name}`]?.()
      } catch (error) {
        failed(error)
      }
    })
  }

  // Under every rule of the page's own (`:where` weighs nothing).
  const base = document.createElement('style')
  base.textContent = `
:where(html) { background: var(--kore-surface); color: var(--kore-text); font: 400 var(--kore-size)/1.5 var(--kore-font); -webkit-text-size-adjust: 100%; -webkit-font-smoothing: antialiased; }
:where(*, ::before, ::after) { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
:where(body) { margin: 0; padding: calc(var(--kore-top) + 1.2em) 1.2em 3em; }
:where(button, input, select) { font: inherit; color: inherit; background: none; border: 0; padding: 0; margin: 0; }
:where(a) { color: var(--kore-accent); }
:where(:focus-visible) { outline: 2px solid var(--kore-accent); outline-offset: 2px; }
:where(::selection) { background: var(--kore-accent-soft); }`
  // Without it an iPhone lays the page out for a desk and shrinks it to fit;
  // a page's own, read later, wins.
  const viewport = document.createElement('meta')
  viewport.name = 'viewport'
  viewport.content = 'width=device-width, initial-scale=1'
  document.documentElement.prepend(viewport, base)
})()
