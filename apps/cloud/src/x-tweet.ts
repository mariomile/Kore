import { markdownLink } from '@kore/core/x/post-card'

/** X API v2 post shapes, as far as the bookmark sync reads them. */

export interface XUser {
  id: string
  name: string
  username: string
  profile_image_url?: string
}
export interface XUrl {
  url: string
  expanded_url?: string
  display_url?: string
  media_key?: string
}
export interface XTweet {
  id: string
  text: string
  created_at?: string
  author_id?: string
  note_tweet?: { text: string; entities?: { urls?: XUrl[] } }
  entities?: { urls?: XUrl[] }
  attachments?: { media_keys?: string[] }
  referenced_tweets?: { type: string; id: string }[]
}
export interface XMedia {
  media_key: string
  type: string
  url?: string
  preview_image_url?: string
}
export interface XPage {
  data?: XTweet[]
  includes?: { users?: XUser[]; media?: XMedia[]; tweets?: XTweet[] }
  meta?: { next_token?: string }
}

function decodeEntities(text: string): string {
  return text.replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&amp;', '&')
}

/**
 * The post's words as Markdown: long posts whole (`note_tweet`), each t.co
 * link put back as the link it stands for, and the links X adds for the
 * post's own pictures and quoted post dropped (the card draws those).
 */
export function postWords(tweet: XTweet, quotedUrl: string | null): string {
  const text = tweet.note_tweet?.text ?? tweet.text
  const urls = tweet.note_tweet?.entities?.urls ?? tweet.entities?.urls ?? []
  let words = decodeEntities(text)
  for (const link of urls) {
    const target = link.expanded_url ?? link.url
    const own =
      link.media_key !== undefined ||
      /^https:\/\/(?:x|twitter)\.com\/[^/]+\/status\/\d+\/(?:photo|video)\//.test(target) ||
      (quotedUrl !== null && sameStatus(target, quotedUrl))
    words = words.replaceAll(link.url, own ? '' : markdownLink(target, link.display_url ?? target))
  }
  return words.trim()
}

function sameStatus(a: string, b: string): boolean {
  const id = (url: string) => /\/status\/(\d+)/.exec(url)?.[1] ?? null
  return id(a) !== null && id(a) === id(b)
}

export function statusUrl(handle: string, id: string): string {
  return `https://x.com/${handle}/status/${id}`
}
