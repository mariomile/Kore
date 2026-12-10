import { parseChangelog, type ChangelogRelease } from '@kore/core'

/**
 * The app's own `CHANGELOG.md`, bundled as text and loaded only when "What's
 * new" is first needed: it grows with every release and nothing at launch
 * reads it. A glob rather than a plain dynamic import keeps the file out of
 * the main chunk and lets a checkout without it compile to an empty list.
 */
const changelog = import.meta.glob<string>('../../CHANGELOG.md', {
  query: '?raw',
  import: 'default',
})

let releases: Promise<ChangelogRelease[]> | null = null

/** Every Kore release with user-facing changes, newest first. Memoized. */
export function loadChangelog(): Promise<ChangelogRelease[]> {
  releases ??= (async () => {
    const load = Object.values(changelog)[0]
    return load === undefined ? [] : parseChangelog(await load())
  })()
  return releases
}
