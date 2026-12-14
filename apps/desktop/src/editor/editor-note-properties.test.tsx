import { describe, expect, it, onTestFinished, vi } from 'vitest'
import { render } from 'vitest-browser-react'
import { userEvent } from 'vitest/browser'
import '@/styles/index.css'
import { NoteEditor } from './note-editor'
import { NoteInlineTitle } from './note-inline-title'

const header = vi.hoisted(() => ({ bare: false }))

vi.mock('@/components/notes/note-properties-header', () => ({
  NotePropertiesHeader: () =>
    header.bare ? (
      <section aria-label="Properties" data-bare-properties="" className="h-6">
        Add tag
      </section>
    ) : (
      <section aria-label="Properties" className="h-16 border-b border-border">
        Status: To do
      </section>
    ),
}))

vi.mock('@/components/notes/note-properties-shown', () => ({
  useNotePropertiesShown: () => (header.bare ? 'bare' : 'fields'),
}))

const { EditorNoteProperties } = await import('./editor-note-properties')

function rect(selector: string): DOMRect {
  return document.querySelector(selector)!.getBoundingClientRect()
}

function slot(): HTMLElement | null {
  return document.querySelector<HTMLElement>('.kore-note-properties-slot')
}

function bare(): void {
  header.bare = true
  onTestFinished(() => {
    header.bare = false
  })
}

/**
 * The test browser pins reduced motion, whose 0.01 ms transitions show every
 * change a frame late. The frames checked here are the ones drawn without.
 */
function withoutMotion(): void {
  const instant = document.createElement('style')
  instant.textContent = '* { transition-duration: 0s !important; }'
  document.head.append(instant)
  onTestFinished(() => {
    instant.remove()
  })
}

function nextFrames(): Promise<unknown> {
  return new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve)))
}

async function renderNote(content: string): Promise<void> {
  await render(
    <NoteEditor initialContent={content}>
      <EditorNoteProperties path="notes/project.md" />
    </NoteEditor>,
  )
  await expect.poll(slot).not.toBeNull()
}

/** A typed note with no title line, which `NoteInlineTitle` names. */
async function renderNamedNote(): Promise<void> {
  await render(
    <NoteEditor initialContent={'Body without a title line'}>
      <NoteInlineTitle title="Project" indexedName={null} rename={null} />
      <EditorNoteProperties path="notes/project.md" />
    </NoteEditor>,
  )
}

/** Title, fields and body are stacked in that order, without overlapping. */
function expectStacked(title: DOMRect | null, body: DOMRect): void {
  const fields = slot()!.getBoundingClientRect()
  expect(fields.height).toBeGreaterThan(0)
  if (title !== null) expect(fields.top).toBeGreaterThanOrEqual(title.bottom)
  // Half a pixel: the body's margin and the fields' height round apart.
  expect(body.top).toBeGreaterThanOrEqual(fields.bottom - 0.5)
}

describe('EditorNoteProperties', () => {
  it('draws typed fields inside the editor, between the title and the body', async () => {
    await renderNote('# Project\n\nBody')

    const fields = slot()!
    expect(fields.parentElement?.classList.contains('ProseMirror')).toBe(true)
    expect(fields.previousElementSibling?.tagName).toBe('H1')
    expect(fields.contentEditable).toBe('false')
    expectStacked(rect('.ProseMirror > h1'), rect('.ProseMirror > p'))
  })

  it('lays the note out with its fields in place from the first frame', async () => {
    withoutMotion()
    // Read in the first frame's animation callbacks, the layout that paints.
    const firstFrame = new Promise<number>((resolve) => {
      const watch = new MutationObserver(() => {
        if (document.querySelector('.ProseMirror > p') === null || slot() === null) return
        watch.disconnect()
        requestAnimationFrame(() => {
          resolve(rect('.ProseMirror > p').top - rect('.ProseMirror').top)
        })
      })
      watch.observe(document.body, { childList: true, subtree: true })
    })
    await renderNote('# Project\n\nBody')

    const placedAt = await firstFrame
    await nextFrames()
    expect(rect('.ProseMirror > p').top - rect('.ProseMirror').top).toBe(placedAt)
  })

  it('keeps the same fields while the body is typed in', async () => {
    await renderNote('# Project\n\nBody')
    const fields = slot()
    const body = document.querySelector<HTMLElement>('.ProseMirror > p')!

    await userEvent.click(body)
    await userEvent.keyboard('{End} and more')

    await expect.poll(() => body.textContent).toContain('and more')
    expect(slot()).toBe(fields)
    expectStacked(rect('.ProseMirror > h1'), body.getBoundingClientRect())
  })

  it('hides a tag-only membership line and keeps a sentence that mentions the tag', async () => {
    await renderNote('# Project\n\n#project\n\nSee also #project later.')

    await expect.poll(() => document.querySelectorAll('.md-tag').length).toBeGreaterThan(0)
    await expect
      .poll(
        () =>
          [...document.querySelectorAll('.ProseMirror > p')].map((node) => ({
            text: node.textContent,
            hidden: getComputedStyle(node).visibility === 'hidden',
          })),
        { timeout: 4000 },
      )
      .toEqual([
        { text: '#project', hidden: true },
        { text: 'See also #project later.', hidden: false },
      ])
  })

  it('places fields under a title that follows a blank line after the frontmatter', async () => {
    await renderNote('\n# Project\n\nBody')

    expect(slot()!.previousElementSibling?.tagName).toBe('H1')
    const body = [...document.querySelectorAll<HTMLElement>('.ProseMirror > p')].find(
      (node) => node.textContent === 'Body',
    )!
    expectStacked(rect('.ProseMirror > h1'), body.getBoundingClientRect())
  })

  it('places fields under a name drawn after the note opened', async () => {
    await renderNamedNote()

    await expect
      .poll(() => slot()?.previousElementSibling?.classList.contains('kore-inline-title'))
      .toBe(true)
    expectStacked(rect('.kore-inline-title'), rect('.ProseMirror > p'))
  })

  it('shows fields above the body of a note with no title line', async () => {
    await renderNote('Body without a title')

    expect(slot()!.previousElementSibling).toBeNull()
    expectStacked(null, rect('.ProseMirror > p'))
  })

  it('offers "Add a type" under a title, never above a note with no title line', async () => {
    bare()
    await renderNote('# Project\n\nBody')
    expect(slot()!.previousElementSibling?.tagName).toBe('H1')
  })

  it('draws no fields on a bare note with no title line', async () => {
    bare()
    await render(
      <NoteEditor initialContent={'Body without a title'}>
        <EditorNoteProperties path="notes/project.md" />
      </NoteEditor>,
    )
    await expect.poll(() => document.querySelector('.ProseMirror > p')).not.toBeNull()
    await nextFrames()
    expect(slot()).toBeNull()
  })
})
