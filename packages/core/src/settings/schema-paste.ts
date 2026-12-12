import { matchEmbed } from '@meowdown/markdown'
import { z } from 'zod'
import { LINK_LOOKS, type LinkLook } from '../markdown/link-look'

/**
 * Whether pasting into a note also files what was pasted as a resource card
 * (`notes/resource-….md`) in its collection: Links, Images, PDFs or Files.
 * Off by default (Mario, 2026-11-10): a paste is just a paste until the user
 * opts a kind in. Deliberate captures (share sheet, extension, `kore
 * capture`) always save, since saving is their whole intent.
 */
export const pasteCollectLinksSchema = z.boolean().catch(false)
export const pasteCollectImagesSchema = z.boolean().catch(false)
export const pasteCollectPdfsSchema = z.boolean().catch(false)
export const pasteCollectFilesSchema = z.boolean().catch(false)

/**
 * Whether a collected link card also keeps the page's text or the video's
 * transcript. It is an outbound fetch, so it can be switched off on its own;
 * it only applies while links are collected.
 */
export const pasteSaveLinkTextSchema = z.boolean().catch(true)

export interface PasteCollectSettings {
  pasteCollectLinks: boolean
  pasteCollectImages: boolean
  pasteCollectPdfs: boolean
  pasteCollectFiles: boolean
}

/** Whether a pasted resource of this kind gets a collection card. */
export function pasteCollects(
  settings: PasteCollectSettings,
  kind: 'link' | 'image' | 'pdf' | 'file',
): boolean {
  switch (kind) {
    case 'link':
      return settings.pasteCollectLinks
    case 'image':
      return settings.pasteCollectImages
    case 'pdf':
      return settings.pasteCollectPdfs
    case 'file':
      return settings.pasteCollectFiles
  }
}

/**
 * How a web address pasted alone on an empty line reads (Settings, Writing,
 * Links), by site: a YouTube video, an X post, any other page. The look is
 * written as the link's Markdown at paste time (`link-look`), so changing a
 * default never restyles a note; holding or right-clicking the link changes
 * that one link. YouTube and X read as the real thing; other pages as a card.
 * Kore Native keeps the same three defaults (`links-storage.md`).
 */
const linkLookSchema = z.enum(LINK_LOOKS as [LinkLook, ...LinkLook[]])
export const pasteLinkLookYouTubeSchema = linkLookSchema.catch('preview')
export const pasteLinkLookXSchema = linkLookSchema.catch('preview')
export const pasteLinkLookOtherSchema = linkLookSchema.catch('card')

export interface PasteLinkLookSettings {
  pasteLinkLookYouTube: LinkLook
  pasteLinkLookX: LinkLook
  pasteLinkLookOther: LinkLook
}

/** The site group a pasted address falls in, for its default look. */
export type PasteLinkSite = 'youtube' | 'x' | 'other'

/** Which of the three Links defaults `url` takes. */
export function pasteLinkSite(url: string): PasteLinkSite {
  switch (matchEmbed(url)) {
    case 'youtube-video':
      return 'youtube'
    case 'x-post':
      return 'x'
    default:
      return 'other'
  }
}

/** The look a web address pasted alone on an empty line takes. */
export function pastedLinkLook(settings: PasteLinkLookSettings, url: string): LinkLook {
  switch (pasteLinkSite(url)) {
    case 'youtube':
      return settings.pasteLinkLookYouTube
    case 'x':
      return settings.pasteLinkLookX
    case 'other':
      return settings.pasteLinkLookOther
  }
}
