// A live page in a browser, with a made-up vault behind `kore`: the prelude,
// the theme and the policy are the app's own files.
import { readFileSync } from 'node:fs'
import { createServer } from 'node:http'
import { createRequire } from 'node:module'
import { join } from 'node:path'

const playwright = createRequire(import.meta.url)('playwright')
export const read = (path) => readFileSync(join(import.meta.dirname, path), 'utf8')
const prelude = read('../KoreNative/Web/live-page.js')
const policy = [
  ...read('../KoreNative/LivePages/LivePageFrame.swift')
    .match(/static let policy = \[([\s\S]*?)\]\.joined/)[1]
    .matchAll(/"([^"]+)"/g),
]
  .map((match) => match[1])
  .join('; ')

export const light = {
  surface: '#fff',
  text: '#17181c',
  'text-secondary': '#6b6f76',
  'text-muted': '#6f737b',
  active: 'rgba(18,19,23,.06)',
  'line-strong': 'rgba(18,19,23,.13)',
  accent: '#4f46e5',
  'accent-soft': '#e0e7ff',
}
export const dark = {
  surface: '#17171b',
  text: '#ededf0',
  'text-secondary': '#9fa1a7',
  'text-muted': '#8d8f97',
  active: 'rgba(255,255,255,.07)',
  'line-strong': 'rgba(255,255,255,.14)',
  accent: '#7b7ef4',
  'accent-soft': 'rgba(123,126,244,.16)',
}

export const TODAY = Date.parse('2026-12-22T12:00:00Z')
export const day = (ago) => new Date(TODAY - ago * 864e5).toISOString().slice(0, 10)

let failures = 0
export async function check(name, run) {
  try {
    await run()
    console.log('ok   ' + name)
  } catch (error) {
    failures++
    console.log(`FAIL ${name}\n     ${String(error.message).replaceAll('\n', '\n     ')}`)
  }
}

// The app runs its scripts once <html> exists; Playwright's own come before
// that, so here they are put at the top of the head. `?plain` is another app.
let scripts = '',
  html = ''
const server = createServer((request, response) => {
  response.writeHead(200, {
    'content-type': 'text/html; charset=utf-8',
    'content-security-policy': policy,
  })
  response.end(request.url === '/?plain' ? html : html.replace('<head>', () => '<head>' + scripts))
})
const inline = (code) => `<script>${code.replaceAll('</script', '<\\/script')}</script>`
await new Promise((ready) => server.listen(0, '127.0.0.1', ready))
const url = `http://127.0.0.1:${server.address().port}/`
const browser = await playwright[process.env.PROBE_ENGINE ?? 'chromium'].launch()

export async function finish() {
  await browser.close()
  server.close()
  if (failures) process.exit(1)
}

/** A file as any browser opens it: nothing of Kore's around it. */
export async function show(file, { width = 390, height = 844, theme = light } = {}) {
  const context = await browser.newContext({
    viewport: { width, height },
    deviceScaleFactor: 2,
    javaScriptEnabled: false,
    colorScheme: theme === dark ? 'dark' : 'light',
  })
  const page = await context.newPage()
  await page.setContent(file)
  return { page, close: () => context.close() }
}

/** The part of two pictures of one size that is not the same, 0 to 1. */
export async function differing(one, other) {
  const page = await browser.newPage()
  const part = await page.evaluate(
    async (pictures) => {
      const [a, b] = await Promise.all(
        pictures.map(async (data) => {
          const image = new Image()
          image.src = 'data:image/png;base64,' + data
          await image.decode()
          const canvas = new OffscreenCanvas(image.width, image.height),
            context = canvas.getContext('2d')
          context.drawImage(image, 0, 0)
          return context.getImageData(0, 0, image.width, image.height).data
        }),
      )
      if (a.length !== b.length) return 1
      let moved = 0
      for (let i = 0; i < a.length; i += 4)
        if (
          Math.abs(a[i] - b[i]) + Math.abs(a[i + 1] - b[i + 1]) + Math.abs(a[i + 2] - b[i + 2]) >
          48
        )
          moved++
      return moved / (a.length / 4)
    },
    [one, other].map((picture) => picture.toString('base64')),
  )
  await page.close()
  return part
}

/** `items` answers every question, or those of one kind each by its name. */
export async function open(
  file,
  {
    width = 390,
    height = 844,
    theme = light,
    size = 17,
    top = 0,
    items = [],
    beside = false,
    reading = false,
    error = null,
    absent = [],
    touch = false,
    acts = false,
  } = {},
) {
  html = file
  const context = await browser.newContext({
    viewport: { width, height },
    deviceScaleFactor: 2,
    hasTouch: touch,
    colorScheme: theme === dark ? 'dark' : 'light',
  })
  const page = await context.newPage()
  const errors = []
  page.on('pageerror', (error) => errors.push(error.message))
  await page.clock.install({ time: new Date(TODAY) })
  const fake = ({ items, beside, reading, error, absent }) => {
    window.fake = {
      items,
      beside,
      reading,
      error,
      absent,
      asked: [],
      limit: 500,
      change: () => true,
    }
    window.webkit = {
      messageHandlers: {
        kore: {
          postMessage: async (json) => {
            const question = JSON.parse(json),
              fake = window.fake
            fake.asked.push(question)
            if (question.ask === 'open') return JSON.stringify({ beside: fake.beside })
            if (question.ask === 'tick' || question.ask === 'choose')
              return JSON.stringify({ changed: fake.change(question) })
            if (question.ask === 'failed' || question.ask === 'summary') return '{}'
            if (fake.error) return JSON.stringify({ error: fake.error })
            const items = fake.items[question.ask] ?? fake.items,
              { limit: wanted = 200, after = 0 } = question,
              limit = Math.min(wanted, fake.limit),
              end = after + limit
            return JSON.stringify({
              items: items.slice(after, end),
              total: items.length,
              missing: [],
              absent: fake.absent,
              reading: fake.reading,
              ...(end < items.length && { next: end }),
            })
          },
        },
      },
    }
  }
  const paint = ({ vars, scheme }) => {
    const style = document.documentElement.style
    style.colorScheme = scheme
    for (const [name, value] of Object.entries(vars)) style.setProperty('--kore-' + name, value)
  }
  const vars = {
    ...theme,
    size: size + 'px',
    font: 'Inter, -apple-system, system-ui, sans-serif',
    top: top + 'px',
  }
  scripts =
    inline(`(${fake})(${JSON.stringify({ items, beside, reading, error, absent })})`) +
    inline(prelude) +
    inline(`kore.acts = ${acts}`) +
    inline(`(${paint})(${JSON.stringify({ vars, scheme: theme === dark ? 'dark' : 'light' })})`)
  await page.goto(url)
  await page.waitForFunction(
    () =>
      document.querySelector('#by').hidden === false ||
      window.fake.asked.some((question) => question.ask === 'failed'),
  )
  return {
    page,
    errors,
    asked: (kind) =>
      page.evaluate((kind) => window.fake.asked.filter((question) => question.ask === kind), kind),
    close: () => context.close(),
  }
}
