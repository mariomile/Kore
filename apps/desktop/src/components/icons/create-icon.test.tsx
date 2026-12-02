import { afterEach, describe, expect, it } from 'vitest'
import { render } from 'vitest-browser-react'
import '@/styles/index.css'
import { Check, Plus } from '@/components/icons'

/** The drawn weight and scaling mode of a glyph's first stroked shape. */
function strokeOf(container: HTMLElement, testId: string): { width: string; effect: string } {
  const shape = container.querySelector(`[data-testid="${CSS.escape(testId)}"] path`)
  if (shape === null) {
    throw new Error(`no path in ${testId}`)
  }
  const style = getComputedStyle(shape)
  return { width: style.strokeWidth, effect: style.vectorEffect }
}

describe('icon stroke', () => {
  afterEach(() => {
    delete document.documentElement.dataset.mobilePlatform
  })

  it('scales with the glyph on the Mac', async () => {
    const { container } = await render(<Plus data-testid="plus" className="size-6" />)

    expect(strokeOf(container, 'plus')).toEqual({ width: '2px', effect: 'none' })
  })

  it('draws one weight at every size on iPhone, keeping a call site’s emphasis', async () => {
    document.documentElement.dataset.mobilePlatform = 'ios'
    const { container } = await render(
      <>
        <Plus data-testid="large" className="size-6" />
        <Plus data-testid="small" className="size-4" />
        <Check data-testid="emphasised" className="size-4" strokeWidth={2.5} />
      </>,
    )

    expect(strokeOf(container, 'large')).toEqual({
      width: '1.5px',
      effect: 'non-scaling-stroke',
    })
    expect(strokeOf(container, 'small').width).toBe('1.5px')
    expect(strokeOf(container, 'emphasised').width).toBe('1.875px')
  })
})
