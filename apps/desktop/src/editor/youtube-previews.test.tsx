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

  it('shows saved moments as chips under the video and plays from one', async () => {
    let handle: NoteEditorHandle | null = null
    await render(
      <NoteEditor
        initialContent={`${SAVED}\n\n- [0:00](https://youtu.be/dQw4w9WgXcQ?t=0) Intro\n- [7:05](https://youtu.be/dQw4w9WgXcQ?t=425) Latency\n\nafter`}
        handleRef={(grabbed) => {
          handle = grabbed
        }}
      >
        <YouTubePreviews />
      </NoteEditor>,
    )
    const chips = () =>
      [...document.querySelectorAll('.kore-yt-moments .kore-yt-moment')].map(
        (chip) => chip.textContent,
      )
    await expect.poll(chips).toEqual(['0:00 Intro', '7:05 Latency', '+ Save moment'])

    await page.getByRole('button', { name: 'Play from 7:05' }).click()
    await expect
      .poll(() => document.querySelector('.kore-yt-frame')?.getAttribute('src'))
      .toContain('start=425')

    // A new moment goes after the ones already saved, and shows as a chip.
    await page.getByRole('button', { name: 'Save this moment to the note' }).click()
    await expect
      .poll(() => handle!.getMarkdown())
      .toContain('Latency\n- [7:05](https://youtu.be/dQw4w9WgXcQ?t=425)')
    await expect.poll(() => chips().length).toBe(4)
  })
})
