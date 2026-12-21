import { ASSETS_DIR } from '@kore/core/graph/paths'
import { getVaultLayout } from '@kore/core/graph/vault-layout'
import { largeXAvatar, xAvatarFileName, xImageFileName, xPostCard } from '@kore/core/x/post-card'
import type { FileStore } from './files'
import { X_AUTHOR, type XEnv, xFetch } from './x-account'
import { type XPage, type XTweet, postWords, statusUrl } from './x-tweet'

/** What drawing a card may spend and where its pictures go. */
export interface CardContext {
  env: XEnv
  files: FileStore | null
  budget: { take(): boolean }
}

/** How many outside fetches drawing this post's card may take: its pictures and the avatar. */
export function fetchesFor(tweet: XTweet): number {
  return (tweet.attachments?.media_keys?.length ?? 0) + 1
}

/** Keep a picture in the vault, or give back its remote URL when it cannot be kept now. */
async function keptImage(context: CardContext, url: string, name: string): Promise<string> {
  // `null` is Kore's own `assets/`; `''` is the vault root (Obsidian's "/").
  const folder = getVaultLayout().attachmentFolder ?? ASSETS_DIR
  const path = folder === '' ? name : `${folder}/${name}`
  const { files, env } = context
  if (files === null || env.FILES === undefined) {
    return url
  }
  if (await files.has(path)) {
    return path
  }
  if (!context.budget.take()) {
    return url
  }
  try {
    const response = await xFetch(env)(url)
    if (!response.ok) {
      return url
    }
    await files.keep(env.FILES, path, await response.arrayBuffer(), X_AUTHOR)
    return path
  } catch {
    return url
  }
}

/**
 * A bookmarked post as the card the share sheet draws (`xPostCard`): its
 * words with links put back, its pictures and the author's avatar kept in
 * the vault's attachment folder, a video as its poster, the quoted post below.
 */
export async function cardOf(
  context: CardContext,
  tweet: XTweet,
  page: XPage,
): Promise<{
  card: string
  url: string
  name: string
  handle: string
  words: string
  createdAt: string
}> {
  const users = new Map((page.includes?.users ?? []).map((user) => [user.id, user]))
  const media = new Map((page.includes?.media ?? []).map((item) => [item.media_key, item]))
  const tweets = new Map((page.includes?.tweets ?? []).map((item) => [item.id, item]))
  const author = users.get(tweet.author_id ?? '')
  const handle = author?.username ?? 'i'
  const url = statusUrl(handle, tweet.id)
  const quotedRef = tweet.referenced_tweets?.find((ref) => ref.type === 'quoted')
  const quotedTweet = quotedRef === undefined ? undefined : tweets.get(quotedRef.id)
  const quotedAuthor = users.get(quotedTweet?.author_id ?? '')
  const quotedUrl =
    quotedTweet === undefined ? null : statusUrl(quotedAuthor?.username ?? 'i', quotedTweet.id)
  const words = postWords(tweet, quotedUrl)
  const pictures = (tweet.attachments?.media_keys ?? []).flatMap((key) => {
    const item = media.get(key)
    const image = item?.type === 'photo' ? item.url : item?.preview_image_url
    return image === undefined ? [] : [{ image, video: item?.type !== 'photo' }]
  })
  const images: string[] = []
  for (const [index, picture] of pictures.entries()) {
    images.push(
      await keptImage(context, picture.image, xImageFileName(tweet.id, index + 1, picture.image)),
    )
  }
  const avatarUrl = author?.profile_image_url
  const avatar =
    avatarUrl === undefined
      ? null
      : await keptImage(context, largeXAvatar(avatarUrl), xAvatarFileName(handle, avatarUrl))
  const createdAt = tweet.created_at ?? ''
  const card = xPostCard({
    url,
    author: author === undefined ? null : { name: author.name, handle, createdAt, avatar },
    words,
    images,
    video: pictures.some((picture) => picture.video),
    quoted:
      quotedTweet === undefined || quotedUrl === null
        ? null
        : {
            url: quotedUrl,
            name: quotedAuthor?.name ?? '',
            handle: quotedAuthor?.username ?? 'i',
            words: postWords(quotedTweet, null),
          },
  })
  return { card, url, name: author?.name ?? '', handle, words, createdAt }
}
