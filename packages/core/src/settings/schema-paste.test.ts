import { describe, expect, it } from 'vitest'
import { DEFAULT_SETTINGS, settingsSchema } from './schema'
import { pasteCollects, pastedLinkLook, pasteLinkSite } from './schema-paste'

describe('pasted resource settings', () => {
  it('collect nothing by default and keep link text once links are on', () => {
    expect(DEFAULT_SETTINGS.pasteCollectLinks).toBe(false)
    expect(DEFAULT_SETTINGS.pasteCollectImages).toBe(false)
    expect(DEFAULT_SETTINGS.pasteCollectPdfs).toBe(false)
    expect(DEFAULT_SETTINGS.pasteCollectFiles).toBe(false)
    expect(DEFAULT_SETTINGS.pasteSaveLinkText).toBe(true)
  })

  it('degrade invalid values to their defaults', () => {
    const parsed = settingsSchema.parse({
      pasteCollectLinks: 'yes',
      pasteSaveLinkText: 1,
    })
    expect(parsed.pasteCollectLinks).toBe(false)
    expect(parsed.pasteSaveLinkText).toBe(true)
  })

  it('maps each resource kind to its own switch', () => {
    const settings = settingsSchema.parse({
      pasteCollectLinks: true,
      pasteCollectPdfs: true,
    })
    expect(pasteCollects(settings, 'link')).toBe(true)
    expect(pasteCollects(settings, 'image')).toBe(false)
    expect(pasteCollects(settings, 'pdf')).toBe(true)
    expect(pasteCollects(settings, 'file')).toBe(false)
  })
})

describe('pasted link looks', () => {
  it('preview YouTube and X, card everything else, by default', () => {
    expect(DEFAULT_SETTINGS.pasteLinkLookYouTube).toBe('preview')
    expect(DEFAULT_SETTINGS.pasteLinkLookX).toBe('preview')
    expect(DEFAULT_SETTINGS.pasteLinkLookOther).toBe('card')
  })

  it('degrade an unknown look to the default', () => {
    expect(settingsSchema.parse({ pasteLinkLookOther: 'huge' }).pasteLinkLookOther).toBe('card')
  })

  it('pick the default by site', () => {
    const settings = settingsSchema.parse({
      pasteLinkLookYouTube: 'mention',
      pasteLinkLookX: 'plain',
      pasteLinkLookOther: 'preview',
    })
    expect(pasteLinkSite('https://youtu.be/aircAruvnKk')).toBe('youtube')
    expect(pastedLinkLook(settings, 'https://www.youtube.com/watch?v=aircAruvnKk')).toBe('mention')
    expect(pastedLinkLook(settings, 'https://x.com/jack/status/20')).toBe('plain')
    expect(pastedLinkLook(settings, 'https://stripe.com/pricing')).toBe('preview')
  })
})
