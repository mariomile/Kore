import { z } from 'zod'
import { markdownLink } from '@kore/core/x/post-card'

/** X API v2 answers, as far as the bookmark sync reads them. */

const userSchema = z.object({
  id: z.string(),
  name: z.string(),
  username: z.string(),
  profile_image_url: z.string().optional(),
})

const entitiesSchema = z.object({
  urls: z
    .array(
      z.object({
        url: z.string(),
        expanded_url: z.string().optional(),
        display_url: z.string().optional(),
        media_key: z.string().optional(),
      }),
    )
    .optional(),
})

const tweetSchema = z.object({
  id: z.string().regex(/^\d+$/),
  text: z.string(),
  created_at: z.string().optional(),
  author_id: z.string().optional(),
  note_tweet: z.object({ text: z.string(), entities: entitiesSchema.optional() }).optional(),
  entities: entitiesSchema.optional(),
  attachments: z.object({ media_keys: z.array(z.string()).optional() }).optional(),
  referenced_tweets: z.array(z.object({ type: z.string(), id: z.string() })).optional(),
})

const mediaSchema = z.object({
  media_key: z.string(),
  type: z.string(),
  url: z.string().optional(),
  preview_image_url: z.string().optional(),
})

export type XTweet = z.infer<typeof tweetSchema>

const metaSchema = z.object({ next_token: z.string().optional() }).optional()

/** A list of `item`, without those X sent in another shape. */
function readable<Item extends z.ZodType>(item: Item) {
  return z
    .array(z.unknown())
    .default([])
    .transform((list) =>
      list.flatMap((value): z.infer<Item>[] => {
        const read = item.safeParse(value)
        return read.success ? [read.data] : []
      }),
    )
}

/**
 * A page of posts, newest first. A post is read on its own ({@link readTweet}),
 * so that one X garbles never holds back the rest.
 */
export const pageSchema = z.object({
  data: z.array(z.looseObject({ id: z.string() })).default([]),
  includes: z
    .object({
      users: readable(userSchema),
      media: readable(mediaSchema),
      tweets: readable(tweetSchema),
    })
    .prefault({}),
  meta: metaSchema,
})

export type XPage = z.infer<typeof pageSchema>

/** One post of a page; throws when X sent it in another shape. */
export function readTweet(post: XPage['data'][number]): XTweet {
  const tweet = tweetSchema.safeParse(post)
  if (!tweet.success) {
    throw new Error('X sent it in a shape Kore can’t read')
  }
  return tweet.data
}

/** A page of the bookmark folders, or of the ids of the posts in one. */
export const foldersSchema = z.object({
  data: z.array(z.object({ id: z.string(), name: z.string().default('') })).default([]),
  meta: metaSchema,
})

/** Who signed in. */
export const meSchema = z.object({ data: userSchema })

/** What X gives for a sign-in or a refresh. */
export const tokenSchema = z.object({
  access_token: z.string(),
  refresh_token: z.string().optional(),
  expires_in: z.number(),
})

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
