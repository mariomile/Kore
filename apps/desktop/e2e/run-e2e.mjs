// End-to-end smoke of the real desktop webview: Chromium drives the actual
// app served by Vite, running on the in-memory dev bridge (seeded graph +
// wasm SQLite index — see src/dev/). No Tauri shell is involved, so this
// covers everything above the IPC line: routing, editors, autosave, the
// webview indexer, FTS-backed panels, and the new-feature flows.
//
// Run with `pnpm e2e` from apps/desktop. The script owns its dev server
// (spawned on E2E_PORT, default 5199) and tears it down; Chromium comes from
// Playwright's own download (`pnpm test:install`), overridable with
// KORE_E2E_CHROMIUM=/path/to/chromium for prebaked environments.
//
// The scenario leans on the seed graph fixtures (src/dev/seed-graph.ts):
// renaming "Kore V2"/"Quarterly Goals" or the "sync over Git." sentence
// there means updating the locators here.
import { spawn } from 'node:child_process'
import { existsSync, mkdirSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { chromium } from 'playwright'

const PORT = process.env['E2E_PORT'] ?? '5199'
const BASE = `http://127.0.0.1:${PORT}/`
// `fileURLToPath`, not `.pathname`: the latter keeps URL percent-encoding, so
// any checkout whose path contains a space resolves to a directory that does
// not exist (`/Dev%20Projects/…`).
const SHOTS = fileURLToPath(new URL('./shots/', import.meta.url))
mkdirSync(SHOTS, { recursive: true })

const results = []
function record(name, error) {
  results.push({ name, ok: error === undefined })
  console.log(
    `${error === undefined ? 'PASS' : 'FAIL'}  ${name}${error ? ` — ${error.message}` : ''}`,
  )
}
async function step(name, fn) {
  try {
    await fn()
    record(name)
  } catch (error) {
    record(name, error)
    throw error
  }
}

// ---- dev server -----------------------------------------------------------
const appDir = fileURLToPath(new URL('..', import.meta.url))
const server = spawn('pnpm', ['dev', '--port', PORT, '--strictPort', '--host', '127.0.0.1'], {
  cwd: appDir,
  stdio: 'ignore',
  detached: true,
})
async function waitForServer() {
  for (let attempt = 0; attempt < 120; attempt += 1) {
    try {
      const response = await fetch(BASE)
      if (response.ok) return
    } catch {
      // not up yet
    }
    await new Promise((resolve) => setTimeout(resolve, 500))
  }
  throw new Error(`dev server did not come up on ${BASE}`)
}
function stopServer() {
  if (server.pid !== undefined) {
    try {
      process.kill(-server.pid, 'SIGTERM')
    } catch {
      // already gone
    }
  }
}

// ---- browser --------------------------------------------------------------
const explicitChromium = process.env['KORE_E2E_CHROMIUM']
const prebaked = '/opt/pw-browsers/chromium'
const executablePath = explicitChromium ?? (existsSync(prebaked) ? prebaked : undefined)

let browser
try {
  await waitForServer()
  browser = await chromium.launch(executablePath ? { executablePath } : {})
  const page = await browser.newPage({ viewport: { width: 1400, height: 900 } })
  page.setDefaultTimeout(20000)

  await step('app boots on the dev bridge with the seeded graph', async () => {
    await page.goto(BASE)
    // Generous first-paint budget: a cold Vite dep re-optimization (new or
    // changed dependencies) can hold the initial bundle well past the
    // default timeout.
    await page
      .getByRole('navigation', { name: 'Primary' })
      .getByText('Daily notes')
      .waitFor({ timeout: 60000 })
    await page.getByText('Morning review with').first().waitFor()
  })
  await page.screenshot({ path: `${SHOTS}01-daily.png` })

  await step('All notes lists the seeded notes', async () => {
    await page.getByRole('navigation', { name: 'Primary' }).getByText('All notes').click()
    await page.getByRole('heading', { name: 'Notes', exact: true }).waitFor()
    await page.getByText('Kore V2').first().waitFor()
  })

  await step('grid toggle switches to the masonry cards', async () => {
    await page.getByRole('button', { name: 'Grid view' }).click()
    await page.getByText('Systems over goals').first().waitFor()
    if (await page.getByText('Updated', { exact: true }).count()) {
      throw new Error('table header still visible in grid view')
    }
  })
  await page.screenshot({ path: `${SHOTS}02-grid.png` })

  await step('a grid card opens its note', async () => {
    await page.locator('[data-note-path="notes/atomic-habits.md"]').click()
    await page.getByText('Systems over goals. Make it obvious').first().waitFor()
  })

  await step('backlinks render on the opened note', async () => {
    await page.getByText(/Incoming backlinks? \(\d+\)/).waitFor()
  })
  await page.screenshot({ path: `${SHOTS}03-note.png` })

  await step('typing an unlinked mention into the Kore V2 note', async () => {
    await page.getByRole('navigation', { name: 'Primary' }).getByText('All notes').click()
    await page.getByRole('button', { name: 'Grid view' }).click()
    await page.getByRole('heading', { name: 'Kore V2' }).click()
    // A single stable editor (the daily stream virtualizes its days). Let the
    // arrival autofocus settle before claiming the caret, then append to the
    // existing paragraph — a split near the H1 would read as a title edit.
    const line = page.getByText('sync over Git.').first()
    await line.waitFor()
    await page.waitForTimeout(900)
    await line.click()
    await page.keyboard.press('End')
    await page.keyboard.type(' Refined the Quarterly Goals draft after dinner.', { delay: 15 })
    // The honest end-to-end signal: the debounced save reaches the store.
    await page.waitForFunction(
      () =>
        String(window.__koreDev.files.read('notes/reflect-v2.md') ?? '').includes(
          'Quarterly Goals draft',
        ),
      undefined,
      { timeout: 15000 },
    )
  })

  await step('the mentioned note shows the Unlinked mentions panel', async () => {
    await page.getByRole('navigation', { name: 'Primary' }).getByText('All notes').click()
    await page.getByRole('button', { name: 'Grid view' }).click()
    await page.getByRole('heading', { name: 'Quarterly Goals', exact: true }).first().click()
    await page.getByText('1k beta signups').first().waitFor()
    await page.getByText(/Unlinked mentions? \(\d+\)/).waitFor({ timeout: 30000 })
    await page.getByText('Refined the').first().waitFor()
  })
  await page.screenshot({ path: `${SHOTS}04-unlinked.png` })

  await step('one-click Link converts the mention into a backlink', async () => {
    const before = await page.getByText(/Incoming backlinks? \((\d+)\)/).textContent()
    const beforeCount = Number(/\((\d+)\)/.exec(before ?? '')?.[1] ?? '0')
    const row = page.locator('section[aria-label="Unlinked mentions"] li').first()
    await row.hover()
    await row.getByRole('button', { name: /^Link/ }).click()
    await page.waitForFunction(
      (expected) => {
        const heading = [...document.querySelectorAll('h3')].find((node) =>
          /Incoming backlinks? \(\d+\)/.test(node.textContent ?? ''),
        )
        const count = Number(/\((\d+)\)/.exec(heading?.textContent ?? '')?.[1] ?? '0')
        return count >= expected
      },
      beforeCount + 1,
      { timeout: 30000 },
    )
    if (await page.getByText(/Unlinked mentions? \(\d+\)/).count()) {
      throw new Error('unlinked mentions section still present after linking')
    }
  })
  await page.screenshot({ path: `${SHOTS}05-linked.png` })

  await step('the visited notes ride the tab strip and switch on click', async () => {
    const strip = page.getByRole('tablist', { name: 'Workspace tabs' })
    await strip.waitFor()
    await strip.getByRole('tab', { name: 'Daily notes' }).waitFor()
    await strip.getByRole('tab', { name: /Quarterly Goals/ }).waitFor()
    // Switch back to Kore V2 through its tab; the note pane follows.
    await strip
      .getByRole('tab', { name: /Kore V2/ })
      .getByText('Kore V2')
      .click()
    await page.getByText('sync over Git.').first().waitFor()
  })
  await page.screenshot({ path: `${SHOTS}06-tabs.png` })

  await step('the two rails collapse and restore independently', async () => {
    const primaryNav = page.getByRole('navigation', { name: 'Primary' })
    await page.getByRole('button', { name: 'Toggle sidebar' }).click()
    if (await primaryNav.count()) {
      throw new Error('left sidebar still mounted after collapsing it')
    }
    // The context rail stands while the left one is hidden.
    await page.getByRole('tab', { name: 'Details' }).waitFor()
    await page.getByRole('button', { name: 'Toggle sidebar' }).click()
    await primaryNav.waitFor()

    await page.getByRole('button', { name: 'Toggle context panel' }).click()
    if (await page.getByRole('tab', { name: 'Details' }).count()) {
      throw new Error('context rail still mounted after collapsing it')
    }
    await primaryNav.waitFor()
    await page.getByRole('button', { name: 'Toggle context panel' }).click()
    await page.getByRole('tab', { name: 'Details' }).waitFor()
  })

  await step('note history opens a version with preview and per-save diff', async () => {
    // The open note's Details rail carries the History section; the dev
    // bridge serves a canned two-version timeline, whose first version is
    // the current content plus one later-removed line.
    await page.getByText(/^Create notes\//).click()
    const dialog = page.getByRole('dialog')
    await dialog.getByText('A line the later edit removed.').waitFor()
    await dialog.getByRole('button', { name: 'Changes' }).click()
    await dialog.getByText('A line the later edit removed.').waitFor()
    await page.keyboard.press('Escape')
    await dialog.waitFor({ state: 'detached' })
  })

  await step('a web link routes into the in-app browser tab', async () => {
    await page.getByRole('navigation', { name: 'Primary' }).getByText('Daily notes').click()
    // The seeded link lives four days back — jump there via the rail calendar
    // (cells carry their full formatted date as the accessible name).
    const today = new Date()
    const target = new Date(Date.now() - 4 * 86_400_000)
    if (target.getMonth() !== today.getMonth() || target.getFullYear() !== today.getFullYear()) {
      await page.getByRole('button', { name: 'Previous month' }).click()
    }
    const month = target.toLocaleString('en-US', { month: 'long' })
    await page
      .getByRole('button', { name: new RegExp(`${month} ${target.getDate()}(?:st|nd|rd|th),`) })
      .first()
      .click()
    const link = page.getByText('Local-first software').first()
    await link.waitFor()
    // In the editor, mod-click is the open gesture (a plain click places
    // the caret).
    await link.click({ modifiers: ['ControlOrMeta'] })
    const activeTab = page.locator('[role="tab"][aria-selected="true"]')
    await activeTab.getByText('Browser', { exact: true }).waitFor()
    await page.getByText('The built-in browser is available in the desktop app.').waitFor()
  })

  await step('an agent profile is born with a soul and becomes active', async () => {
    const openAgents = async () => {
      await page.getByRole('button', { name: 'Search', exact: true }).click()
      const palette = page.getByRole('dialog', { name: 'Command palette' })
      await palette.getByPlaceholder('Search notes, or > for commands…').fill('>Agents')
      await palette.getByText('Agents', { exact: true }).click()
    }
    await openAgents()
    await page.getByRole('button', { name: 'New agent' }).click()
    await page.getByLabel('Agent name').fill('Riley')
    await page.getByRole('button', { name: 'Create agent' }).click()
    // Creation opens the seeded soul for editing…
    await page.getByText('You are Riley, an agent living in this vault.').first().waitFor()
    // …and the profile is active back on Settings → Agents.
    await openAgents()
    await page.getByText('agents/riley').waitFor()
    await page.getByText('Active', { exact: true }).waitFor()
  })

  await step('the Graph view maps the seeded notes and links', async () => {
    // The agent step leaves Settings open, and Settings covers the sidebar.
    await page.getByRole('button', { name: 'Close settings' }).click()
    await page.getByRole('navigation', { name: 'Primary' }).getByText('Graph').click()
    await page.getByRole('heading', { name: 'Graph', exact: true }).waitFor()
    // The seeded graph has linked notes; exact counts vary with earlier steps,
    // so assert the summary's shape and that the canvas surface mounted.
    const summary = await page.getByText(/^\d+ notes · \d+ links$/).textContent()
    const [notes, links] = [...(summary ?? '').matchAll(/\d+/g)].map((m) => Number(m[0]))
    if (!(notes > 0 && links > 0)) {
      throw new Error(`expected a non-empty graph, got "${summary}"`)
    }
    await page.getByRole('img', { name: 'Note graph' }).waitFor()
    // Bringing daily notes in grows the node count.
    await page.getByRole('checkbox', { name: 'Daily notes' }).check()
    const withDailies = await page.getByText(/^\d+ notes · \d+ links$/).textContent()
    const notesWithDailies = Number(/(\d+) notes/.exec(withDailies ?? '')?.[1] ?? '0')
    if (notesWithDailies <= notes) {
      throw new Error(`daily toggle did not add nodes: ${summary} -> ${withDailies}`)
    }
  })
  await page.screenshot({ path: `${SHOTS}07-graph.png` })

  await step('the source note now carries the wiki link on disk', async () => {
    await page.waitForFunction(
      () =>
        String(window.__koreDev.files.read('notes/reflect-v2.md') ?? '').includes(
          '[[Quarterly Goals]]',
        ),
      undefined,
      { timeout: 15000 },
    )
  })
} finally {
  const failures = results.filter((result) => !result.ok)
  console.log(`\n${results.length - failures.length}/${results.length} steps passed`)
  await browser?.close()
  stopServer()
  process.exit(results.length > 0 && failures.length === 0 ? 0 : 1)
}
