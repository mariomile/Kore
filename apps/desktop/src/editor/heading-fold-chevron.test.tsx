import { describe, expect, it } from 'vitest'
import { render } from 'vitest-browser-react'
import '@/styles/index.css'

/**
 * The fold chevron (`heading-fold-plugin.ts`) appears only while a heading is
 * hovered or holds the caret, so if it made the heading's line taller every
 * block below would jump by a couple of pixels each time the pointer crossed
 * a heading. These headings use tight line heights, where the 24px chevron is
 * taller than the text line.
 */
const HEADINGS = [
  { fontSize: '1.5rem', lineHeight: 1.2 },
  { fontSize: '1.25rem', lineHeight: 1.2 },
  { fontSize: '1rem', lineHeight: 1.2 },
  { fontSize: '0.875rem', lineHeight: 1.25 },
]

describe('heading fold chevron', () => {
  it('never changes the height of the heading it sits on', async () => {
    const { container } = await render(
      <div className="kore-editor">
        {HEADINGS.map((style, index) => (
          <div key={style.fontSize}>
            <h2 data-testid={`bare-${index}`} style={{ ...style, margin: 0 }}>
              Meetings
            </h2>
            <h2 data-testid={`chevron-${index}`} style={{ ...style, margin: 0 }}>
              Meetings
              <button type="button" className="kore-fold-toggle" aria-label="Fold section" />
            </h2>
          </div>
        ))}
      </div>,
    )
    const height = (testId: string): number =>
      container.querySelector(`[data-testid="${CSS.escape(testId)}"]`)?.getBoundingClientRect()
        .height ?? -1

    for (const index of HEADINGS.keys()) {
      expect(height(`chevron-${index}`)).toBe(height(`bare-${index}`))
    }
  })
})
