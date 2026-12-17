import { describe, expect, it } from 'vitest'
import { createDevFileStore } from './dev-file-store'

describe('dev file store discovery', () => {
  it('lists eligible root and nested Markdown with native policy parity', () => {
    const files = createDevFileStore({
      'README.md': '# Root',
      'Projects/Plan.md': '# Plan',
      'notes/managed.md': '# Managed',
      '.obsidian/private.md': '# Hidden',
      'Projects/.private/hidden.md': '# Hidden',
      'assets/caption.md': '# Filed with the attachments',
      'assets/photo.png.kore.md': '# The photo described',
      'audio-memos/transcript.md': '# Filed with the recordings',
      'UPPER.MD': '# Wrong suffix',
    })

    expect(files.list().map((file) => file.path)).toEqual([
      'README.md',
      'Projects/Plan.md',
      'notes/managed.md',
      'assets/caption.md',
      'audio-memos/transcript.md',
    ])
  })

  it('lists every visible folder, the ones that hold only attachments too', () => {
    const files = createDevFileStore({
      'Projects/Plan.md': '# Plan',
      '.obsidian/private.md': '# Hidden',
    })

    expect(files.listFolders(['assets/scans/lease.pdf', 'assets/photo.png'])).toEqual([
      'Projects',
      'assets',
      'assets/scans',
    ])
  })
})
