import { cleanup, render } from 'vitest-browser-react'
import { page } from 'vitest/browser'
import { afterEach, it, vi } from 'vitest'
import type { ReactNode } from 'react'

vi.mock('@/components/ui/drawer', () => ({
  Drawer: ({ children }: { children?: ReactNode }) => <>{children}</>,
  DrawerContent: ({ children }: { children?: ReactNode }) => <div>{children}</div>,
  DrawerBody: ({ children }: { children?: ReactNode }) => <div>{children}</div>,
  DrawerTitle: ({ children }: { children?: ReactNode }) => <h2>{children}</h2>,
}))

const { AiPromptDrawer } = await import('@/mobile/ai-prompt-drawer')

afterEach(async () => {
  await cleanup()
})

function frame(): Promise<number> {
  return new Promise((resolve) => requestAnimationFrame(resolve))
}

function snapshot(label: string): string {
  const html = document.documentElement
  const body = document.body
  const option = [...document.querySelectorAll('[role="option"]')].at(-1)
  const positioner = option?.closest('[data-side]')?.parentElement
  const popup = option?.closest('[data-slot="select-content"]')
  const r = option?.getBoundingClientRect()
  const pr = popup?.getBoundingClientRect()
  return JSON.stringify({
    label,
    inner: [innerWidth, innerHeight],
    client: [html.clientWidth, html.clientHeight],
    scroll: [html.scrollHeight, html.scrollTop, scrollY],
    htmlStyle: html.getAttribute('style'),
    bodyStyle: body.getAttribute('style'),
    option: r && [r.x, r.y, r.width, r.height].map(Math.round),
    popup: pr && [pr.x, pr.y, pr.width, pr.height].map((n) => Math.round(n * 10) / 10),
    side: popup?.getAttribute('data-side'),
    popupAnim: popup && getComputedStyle(popup).animationName,
    popupTransform: popup && getComputedStyle(popup).transform,
    positionerStyle: positioner?.getAttribute('style'),
  })
}

it('logs select popup geometry over frames', async () => {
  await render(<AiPromptDrawer prompt="new" open onOpenChange={() => {}} onSave={() => {}} onRemove={() => {}} />)
  console.log(snapshot('before'))
  await page.getByRole('combobox', { name: 'Result' }).click({ force: true })
  for (let i = 0; i < 60; i++) {
    await frame()
    if (i < 10 || i % 10 === 0) console.log(snapshot(`frame ${i}`))
  }
  await new Promise((r) => setTimeout(r, 2000))
  for (let i = 0; i < 5; i++) {
    await frame()
    console.log(snapshot(`late ${i}`))
  }
})
