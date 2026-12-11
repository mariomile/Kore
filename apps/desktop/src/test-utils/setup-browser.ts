import '@/styles/index.css'

// TEMPORARY DEBUG (drop before PR): report page state leaked between tests.
import { beforeEach, expect } from 'vitest'
beforeEach(() => {
  const html = document.documentElement
  const body = document.body
  const state = {
    htmlStyle: html.getAttribute('style'),
    bodyStyle: body.getAttribute('style'),
    htmlAttrs: [...html.attributes].map((a) => a.name).filter((n) => n !== 'lang' && n !== 'class'),
    htmlClass: html.className,
    scroll: [scrollX, scrollY, html.scrollHeight, html.clientWidth, innerWidth],
    bodyChildren: [...body.children].map((c) => `${c.tagName}${c.id ? '#' + c.id : ''}${c.getAttribute('data-base-ui-portal') !== null ? '[portal]' : ''}`).join(','),
    animations: document.getAnimations().length,
  }
  console.log(`LEAKPROBE ${expect.getState().testPath?.split('/src/')[1]} :: ${expect.getState().currentTestName} :: ${JSON.stringify(state)}`)
})

// TEMPORARY DEBUG: sample every option's rect over frames.
export async function probeOptions(label: string): Promise<void> {
  for (let i = 0; i < 12; i++) {
    await new Promise((r) => requestAnimationFrame(r))
    const opts = [...document.querySelectorAll('[role="option"]')].map((o) => {
      const r = o.getBoundingClientRect()
      return [r.top, r.left, r.width, r.height].map((n) => Math.round(n * 100) / 100).join(',')
    })
    const popup = document.querySelector('[data-slot="select-content"]')
    const pos = popup?.parentElement
    const list = popup?.querySelector('[role="listbox"]') ?? popup
    console.log(`OPTPROBE ${label} f${i} t=${Math.round(performance.now())} opts=${opts.join('|')} popupScroll=${popup?.scrollTop}/${popup?.scrollHeight}/${popup?.clientHeight} listScroll=${list?.scrollTop} pos=${pos?.getAttribute('style')} popupStyle=${popup?.getAttribute('style')} anims=${document.getAnimations().map((a) => (a as CSSAnimation).animationName + ':' + a.playState + ':' + Math.round(Number(a.currentTime))).join(';')}`)
  }
}
