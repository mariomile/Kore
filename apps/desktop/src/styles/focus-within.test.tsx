import { describe, expect, it } from 'vitest'

/**
 * WebKit (the app's webview) narrows a :focus-within change by the class, id,
 * tag or attribute in the compound that carries it. A compound with none,
 * such as Tailwind's own `:where(.group):focus-within` or a bare
 * `*:focus-within`, makes every focus change restyle everything under each
 * ancestor of the focused element: the whole window, 30-40 ms on a long
 * note. The group-focus-within variant in index.css is the keyed form.
 */
function unkeyedFocusWithin(selector: string): boolean {
  for (const match of selector.matchAll(/(?<!\\):focus-within/g)) {
    // Step back over the compound's other pseudo-classes to what it is keyed on.
    const compound = selector.slice(0, match.index).replace(/(?<!\\)(?::[a-z-]+)+$/, '')
    const last = compound.at(-1)
    // A name or `]` ends a class, id, tag or attribute, `&` stands for the
    // parent rule; `)` closes a :where() or :is(), which is not a key.
    if (last === undefined || /[\s>+~,*()]/.test(last)) {
      return true
    }
  }
  return false
}

/** Every selector of every rule the page loaded, nested ones included. */
function loadedSelectors(): string[] {
  const selectors: string[] = []
  const walk = (rules: CSSRuleList): void => {
    for (const rule of rules) {
      if (rule instanceof CSSStyleRule) {
        selectors.push(rule.selectorText)
      }
      if ('cssRules' in rule) {
        walk((rule as CSSGroupingRule).cssRules)
      }
    }
  }
  for (const sheet of document.styleSheets) {
    walk(sheet.cssRules)
  }
  return selectors
}

describe(':focus-within selectors', () => {
  it('tells keyed compounds from unkeyed ones', () => {
    expect(unkeyedFocusWithin('.x:is(:where(.group):focus-within *)')).toBe(true)
    expect(unkeyedFocusWithin(':where(.group):hover:focus-within .x')).toBe(true)
    expect(unkeyedFocusWithin('*:focus-within .x')).toBe(true)
    expect(unkeyedFocusWithin(':focus-within > .x')).toBe(true)
    expect(unkeyedFocusWithin('.x:is(.group:focus-within *)')).toBe(false)
    expect(unkeyedFocusWithin(String.raw`.focus-within\:opacity-100:focus-within`)).toBe(false)
    expect(unkeyedFocusWithin('[data-open]:focus-within .x')).toBe(false)
    expect(unkeyedFocusWithin('&:focus-within')).toBe(false)
  })

  it('keys every :focus-within rule the app loads', () => {
    const selectors = loadedSelectors()
    expect(selectors.filter(unkeyedFocusWithin)).toEqual([])
    // The scan sees the app's own utilities, so an empty sheet cannot pass.
    expect(selectors.some((selector) => selector.includes('.group:focus-within'))).toBe(true)
  })
})
