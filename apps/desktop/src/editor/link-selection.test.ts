import { describe, expect, it } from 'vitest'
import { urlFromQuery, wikiLinkForSelection } from './link-selection'

describe('wikiLinkForSelection', () => {
  it('puts the selected text on the note as the link label', () => {
    expect(wikiLinkForSelection('DeepAgent', 'the startup')).toBe('[[DeepAgent|the startup]]')
  })

  it('drops the label when the text already reads as the note name', () => {
    expect(wikiLinkForSelection('DeepAgent', 'deepagent')).toBe('[[DeepAgent]]')
  })

  it('replaces the display part of a path address, keeping the path', () => {
    expect(wikiLinkForSelection('Projects/Captoo/Captoo|Captoo', 'our AEO bet')).toBe(
      '[[Projects/Captoo/Captoo|our AEO bet]]',
    )
    expect(wikiLinkForSelection('Projects/Captoo/Captoo|Captoo', 'Captoo')).toBe(
      '[[Projects/Captoo/Captoo|Captoo]]',
    )
  })

  it('keeps characters a wikilink cannot hold out of the label', () => {
    expect(wikiLinkForSelection('Kore', String.raw`a [b] | c \ d`)).toBe('[[Kore|a b c d]]')
  })
})

describe('urlFromQuery', () => {
  it('reads schemed, www and bare-domain queries as web addresses', () => {
    expect(urlFromQuery('https://getkore.xyz/download')).toBe('https://getkore.xyz/download')
    expect(urlFromQuery('www.craft.do')).toBe('https://www.craft.do')
    expect(urlFromQuery('craft.do/blog')).toBe('https://craft.do/blog')
    expect(urlFromQuery('mailto:hi@getkore.xyz')).toBe('mailto:hi@getkore.xyz')
  })

  it('reads everything else as a note search', () => {
    expect(urlFromQuery('Captoo')).toBeNull()
    expect(urlFromQuery('Captoo Sales Playbook')).toBeNull()
    expect(urlFromQuery('v1.2')).toBeNull()
    expect(urlFromQuery('')).toBeNull()
  })
})
