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

