import type { ReactElement } from 'react'
import { describe, expect, it } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { render } from 'vitest-browser-react'
import '@/test-utils/locator'
import { NoteEditor } from './note-editor'

const LONG_LINK = 'A long title that never fits a narrow column and has to go on to the next lines'

/** What the note is drawn with: our CSS over the one the editor ships. */
function Column({ note }: { note: string }): ReactElement {
  return (
    <div data-testid="column" style={{ width: 280 }}>
      <NoteEditor initialContent={note} />
    </div>
  )
}

async function open(note: string, words: string): Promise<HTMLElement> {
  await render(<Column note={note} />)
  await expect.element(page.locate('.ProseMirror').getByText(words).first()).toBeVisible()
  const editor = document.querySelector<HTMLElement>('.ProseMirror')
  if (editor === null) throw new Error('no editor')
  return editor
}

/** Where the letters of `words` stand. */
function lettersOf(editor: HTMLElement, words: string): DOMRect {
  const walker = document.createTreeWalker(editor, NodeFilter.SHOW_TEXT)
  for (let node = walker.nextNode(); node !== null; node = walker.nextNode()) {
    const start = node.textContent?.indexOf(words) ?? -1
    if (start < 0) continue
    const range = document.createRange()
    range.setStart(node, start)
    range.setEnd(node, start + words.length)
    return range.getBoundingClientRect()
  }
  throw new Error(`no “${words}” in the note`)
}

function middle(rect: DOMRect): number {
  return (rect.top + rect.bottom) / 2
}

describe('the look of a note', () => {
  it('stands a task’s words under a bullet’s, its box beside them with room', async () => {
    const editor = await open('- Bullet\n- [ ] Square\n\n+ [ ] Round\n', 'Bullet')
    const bullet = lettersOf(editor, 'Bullet')
    const boxes = [...editor.querySelectorAll('input[type="checkbox"]')].map((box) =>
      box.getBoundingClientRect(),
    )
    expect(boxes).toHaveLength(2)
    for (const [index, words] of ['Square', 'Round'].entries()) {
      const label = lettersOf(editor, words)
      const box = boxes[index]!
      expect(label.left).toBeCloseTo(bullet.left, 0)
      expect(label.left - box.right).toBeGreaterThanOrEqual(4)
      expect(Math.abs(middle(box) - middle(label))).toBeLessThanOrEqual(2)
    }
  })

  it('takes its margins and its letters from the page, not from the editor’s own theme', async () => {
    const editor = await open('Plain words\n', 'Plain words')
    const column = page.getByTestId('column').element()
    expect(lettersOf(editor, 'Plain words').left).toBeCloseTo(
      column.getBoundingClientRect().left,
      0,
    )
    expect(getComputedStyle(editor).padding).toBe('0px')
  })

  it('wraps a long link inside the column, with no blank line under it', async () => {
    const editor = await open(`[[${LONG_LINK}]]\n\nAfter\n`, 'After')
    const column = page.getByTestId('column').element().getBoundingClientRect()
    const link = lettersOf(editor, LONG_LINK)
    const paragraph = editor.querySelector('p')!
    const line = Number.parseFloat(getComputedStyle(paragraph).lineHeight)
    expect(link.height).toBeGreaterThan(line * 1.5)
    expect(link.right).toBeLessThanOrEqual(column.right + 1)
    expect(paragraph.getBoundingClientRect().height - link.height).toBeLessThan(line)
  })

  it('lets a wrapped link flow like its words', async () => {
    // As a block of its own, WebKit puts an empty line under it.
    const editor = await open(`[[${LONG_LINK}]]\n\nAfter\n`, 'After')
    const chip = editor.querySelector('.md-wikilink-view-preview')
    if (chip === null) throw new Error('no link in the note')
    expect(getComputedStyle(chip).display).toBe('inline')
  })

  it('steps the headings down from the title', async () => {
    const editor = await open('# Title\n\n## Section\n\n### Part\n\nWords\n', 'Words')
    const sizes = ['h1', 'h2', 'h3', 'p'].map((tag) =>
      Number.parseFloat(getComputedStyle(editor.querySelector(tag)!).fontSize),
    )
    expect(sizes[0]).toBeGreaterThan(sizes[1]!)
    expect(sizes[1]).toBeGreaterThan(sizes[2]!)
    expect(sizes[2]).toBeGreaterThanOrEqual(sizes[3]!)
  })

  it('draws a page break stronger than the app’s hairline', async () => {
    const editor = await open('Before\n\n---\n\nAfter\n', 'After')
    const hairline = document.createElement('div')
    hairline.className = 'border-t border-border'
    editor.parentElement?.append(hairline)
    const rule = getComputedStyle(editor.querySelector('hr')!).borderTopColor
    expect(rule).not.toBe(getComputedStyle(hairline).borderTopColor)
    hairline.remove()
  })

  it('opens a menu as one solid block', async () => {
    const editor = await open('Words\n', 'Words')
    await userEvent.click(editor)
    await userEvent.keyboard('{Enter}/heading')
    await expect
      .element(page.locate('[data-testid="slash-menu"] [value="Heading 1 h1"]'))
      .toBeVisible()
    const style = getComputedStyle(page.locate('[data-testid="slash-menu"]').element())
    expect(style.display).not.toBe('inline')
    expect(style.backgroundColor).not.toMatch(/, 0\)$|\/ 0\)$|transparent/)
  })
})
