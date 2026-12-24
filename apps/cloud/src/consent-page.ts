import { agentBrandOf } from '@kore/core/cloud/agent-brands'
import { MAX_AGENT_NAME } from './caller'
import { escapeHtml, htmlPage } from './page'

/**
 * The page an agent (Claude, ChatGPT) opens to ask for the vault. It sends
 * the person into Kore, where they pick the number it shows (`approvals.ts`),
 * and goes back to the agent by itself once they have. A browser on a device
 * without Kore takes the key instead.
 */
export interface ConsentPageProps {
  /** Kore Cloud's own address, so the app can tell the request is for its vault. */
  origin: string
  /** The OAuth library's consent handle. */
  handle: string
  /** The app's request and the number to pick there. */
  approval: { id: string; number: number }
  /** The agent's name, as it gives it. */
  name: string
  /** Where the agent signs in from. */
  host: string
}

/** Kore Native's own scheme on Mac and iPhone; `kore://` may open the older app. */
const APP_SCHEME = 'korenative'

const STYLE = `<style>
main{text-align:center}[hidden]{display:none!important}
.marks{display:flex;justify-content:center;gap:12px;margin-bottom:20px}
.marks>*{width:56px;height:56px;flex:none}
.marks img{width:66px;height:66px;margin:-5px}
.agent{display:grid;place-items:center;border-radius:50%;background:var(--active)}.agent svg{width:28px;height:28px}
.number{font-size:3.5rem;line-height:1;font-weight:600;letter-spacing:-.03em;font-variant-numeric:tabular-nums;margin:28px 0}
.note{margin-top:16px}
details{margin-top:12px}
summary{list-style:none;display:inline-flex;align-items:center;min-height:44px;cursor:pointer;color:var(--text-2);font-size:.875rem;text-decoration:underline;text-decoration-color:var(--line);text-underline-offset:3px;border-radius:6px}
summary::-webkit-details-marker{display:none}
details form{text-align:left;display:grid;gap:14px;margin-top:8px;padding:16px;border-radius:16px;background:var(--sunken)}
.field{display:grid;gap:6px;font-size:.875rem;color:var(--text-2)}
.field input{font:inherit;font-size:1rem;color:var(--text);width:100%;min-height:44px;padding:0 12px;border:1px solid var(--line);border-radius:8px;background:var(--surface);outline:0}
.field input:focus{border-color:var(--line-focus)}
.choices{display:grid;gap:2px;border:0;margin:0;padding:0}
.choices label{display:flex;align-items:center;gap:10px;min-height:40px;cursor:pointer}.choices input{accent-color:var(--fill);width:18px;height:18px;margin:0}
</style>`

/**
 * Asks where the request stands while the page is on screen, and right away
 * when the person comes back from Kore. When the app doesn't open, the page
 * stays in front: only then does it bring up the key.
 */
const SCRIPT = `<script>
(() => {
  const waiting = document.querySelector('[data-view=waiting]')
  const show = (name) => {
    for (const view of document.querySelectorAll('[data-view]')) view.hidden = view.dataset.view !== name
  }
  const finish = document.getElementById('finish')
  const missing = document.getElementById('missing')
  const key = document.getElementById('key')
  const unmiss = () => {
    missing.hidden = true
    key.hidden = false
  }
  let timer = 0
  let asking = false
  let submitting = false
  const ask = async () => {
    clearTimeout(timer)
    if (asking || document.hidden || waiting.hidden) return
    asking = true
    let status = 'pending'
    try {
      const answer = await fetch('/authorize/status', {
        method: 'POST',
        body: new URLSearchParams({ handle: finish.elements.handle.value }),
      })
      if (answer.ok) status = (await answer.json()).status
    } catch {}
    asking = false
    if (status === 'approved') {
      show('connected')
      finish.submit()
    } else if (!submitting && (status === 'denied' || status === 'expired')) {
      // An expired page can no longer send its answer back to the agent.
      document.getElementById('back').hidden = status === 'expired'
      show('ended')
    } else {
      timer = setTimeout(ask, 2000)
    }
  }
  key.querySelector('form').addEventListener('submit', () => { submitting = true })
  document.addEventListener('visibilitychange', () => {
    // Kore opened after all.
    if (document.hidden) unmiss()
    ask()
  })
  addEventListener('pageshow', () => { submitting = false })
  addEventListener('focus', ask)
  document.getElementById('open').addEventListener('click', () => {
    unmiss()
    let left = false
    const leave = () => { left = true }
    addEventListener('blur', leave, { once: true })
    document.addEventListener('visibilitychange', leave, { once: true })
    setTimeout(() => {
      removeEventListener('blur', leave)
      document.removeEventListener('visibilitychange', leave)
      if (left || key.open) return
      missing.hidden = false
      key.hidden = true
    }, 2500)
  })
  document.getElementById('use-key').addEventListener('click', () => {
    unmiss()
    key.open = true
    document.getElementById('key-field').focus()
  })
  ask()
})()
</script>`

function marks(host: string): string {
  const brand = agentBrandOf(host)
  const agent =
    brand === null
      ? ''
      : `<span class="agent"><svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="${brand.path}"/></svg></span>`
  return `<div class="marks"><img src="/icon.png" alt="">${agent}</div>`
}

/** The page behind `/authorize`. */
export function agentConsentPage(props: ConsentPageProps): Response {
  const { approval } = props
  const name = escapeHtml(props.name)
  const host = escapeHtml(props.host)
  const handle = `<input type="hidden" name="handle" value="${escapeHtml(props.handle)}">`
  const link = `${APP_SCHEME}://approve?${new URLSearchParams({ url: props.origin, id: approval.id })}`
  return htmlPage(`${STYLE}<main aria-live="polite">${marks(props.host)}
<section data-view="waiting">
<h1>${name} wants to use Kore</h1>
<p class="muted">Open Kore and tap this number.</p>
<p class="number" data-number="${approval.number}">${approval.number}</p>
<a class="button" id="open" href="${escapeHtml(link)}">Open Kore</a>
<div id="missing" class="note" hidden>
<p class="muted">Kore didn’t open. Is it on this device?</p>
<button type="button" class="button quiet note" id="use-key">Use your key</button>
</div>
<details id="key"><summary>Kore isn’t on this device? Use your key</summary>
<form method="post" action="/authorize">${handle}
<label class="field">Your Kore key<input id="key-field" type="password" name="key" placeholder="Kore Settings, Connect Agents" autocomplete="current-password" required></label>
<label class="field">Name in Activity<input name="agent" value="${name}" maxlength="${MAX_AGENT_NAME}" required></label>
<fieldset class="choices">
<label><input type="radio" name="access" value="write" checked> Read and edit</label>
<label><input type="radio" name="access" value="read"> Read only</label>
</fieldset>
<p class="muted">Notes marked private never leave your devices. You go back to ${host}.</p>
<button class="button" name="decision" value="approve">Allow</button>
<button class="button quiet" name="decision" value="deny" formnovalidate>Don’t allow</button>
</form></details>
</section>
<section data-view="connected" hidden>
<h1>Connected</h1>
<p class="muted">Going back to ${host}…</p>
<form id="finish" method="post" action="/authorize">${handle}<input type="hidden" name="decision" value="kore"></form>
</section>
<section data-view="ended" hidden>
<h1>This request has ended</h1>
<p class="muted">Nothing was connected. Start again from ${name}.</p>
<form id="back" class="note" method="post" action="/authorize">${handle}<button class="button quiet" name="decision" value="deny">Back to ${name}</button></form>
</section>
</main>${SCRIPT}`)
}

/** The request can't be answered any more: spent, expired, or opened in another browser. */
export function endedPage(): Response {
  return htmlPage(
    '<h1>This request has ended</h1><p class="muted">Nothing was connected. Start again from the app you are connecting.</p>',
    410,
  )
}
