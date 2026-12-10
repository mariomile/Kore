import { describe, expect, it } from 'vitest'
import { page } from 'vitest/browser'
import { render } from 'vitest-browser-react'
import '@/test-utils/locator'
import { NoteEditor, type NoteEditorHandle } from './note-editor'
import { YouTubePreviews } from './youtube-previews'

/**
 * A YouTube Preview plays in the note under Kore's own controls, and "Save
 * moment" writes the playing second under it as a timestamped link.
 */

const VIDEO = {
  url: 'https://youtu.be/dQw4w9WgXcQ',
  title: 'How voice agents actually work',
  author_name: 'Kore',
  author_url: 'https://www.youtube.com/@kore',
  thumbnail_url: 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg',
  thumbnail_width: 480,
  thumbnail_height: 360,
  width: 200,
  height: 113,
}

/** The video as saved: the embed and its snapshot, so it draws offline. */
const SAVED = `![](https://youtu.be/dQw4w9WgXcQ)<!-- ${JSON.stringify({
  snapshot: { kind: 'youtube-video', data: VIDEO },
})} -->`

describe('YouTubePreviews', () => {
  it('plays a preview in place and saves the moment under it', async () => {
    let handle: NoteEditorHandle | null = null
    await render(
      <NoteEditor
        initialContent={`${SAVED}\n\nafter`}
        handleRef={(grabbed) => {
          handle = grabbed
        }}
      >
        <YouTubePreviews />
      </NoteEditor>,
    )
    await page.getByRole('button', { name: `Play: ${VIDEO.title}` }).click()
    await expect
      .element(page.getByRole('button', { name: 'Save this moment to the note' }))
      .toBeVisible()
    expect(document.querySelector('.kore-yt-frame')?.getAttribute('src')).toContain('enablejsapi=1')

    await page.getByRole('button', { name: 'Save this moment to the note' }).click()
    await expect
      .poll(() => handle!.getMarkdown())
      .toContain(`${SAVED}\n\n- [0:00](https://youtu.be/dQw4w9WgXcQ?t=0)`)
    await expect.poll(() => handle!.getMarkdown()).toContain('\n\nafter')
  })
})
