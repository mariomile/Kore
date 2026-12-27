import { describe, expect, it } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { render } from 'vitest-browser-react'

/** The rings a component must not be able to bring back with a class. */
const RING = 'focus-visible:outline-2 focus-visible:outline-solid'

async function outlineOf(name: string): Promise<string> {
  const control = page.getByLabelText(name)
  // The keyboard's way in, so a button shows its ring too.
  while (document.activeElement !== control.element()) await userEvent.tab()
  return getComputedStyle(control.element()).outlineStyle
}

describe('the look of what has the keyboard', () => {
  it('draws no ring around a field you type in, whatever its classes', async () => {
    await render(
      <>
        <input aria-label="Name" className={RING} />
        <textarea aria-label="Message" className={RING} />
        <div aria-label="Note" role="textbox" contentEditable tabIndex={0} className={RING} />
      </>,
    )
    expect(await outlineOf('Name')).toBe('none')
    expect(await outlineOf('Message')).toBe('none')
    expect(await outlineOf('Note')).toBe('none')
  })

  it('draws one around a button', async () => {
    await render(<button type="button">Save</button>)
    const save = page.getByRole('button', { name: 'Save' })
    await userEvent.tab()
    expect(document.activeElement).toBe(save.element())
    expect(getComputedStyle(save.element()).outlineStyle).toBe('solid')
  })
})
