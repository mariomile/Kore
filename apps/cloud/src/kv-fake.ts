/** Just enough of a KV namespace (a Map whose entries expire) for the OAuth provider in tests. */
export function fakeKV(): KVNamespace {
  const entries = new Map<string, { value: string; expiresAt: number }>()
  const live = (key: string): string | undefined => {
    const entry = entries.get(key)
    return entry === undefined || entry.expiresAt <= Date.now() ? undefined : entry.value
  }
  const kv = {
    get: async (key: string, options?: string | { type?: string }) => {
      const value = live(key)
      if (value === undefined) {
        return null
      }
      const type = typeof options === 'string' ? options : options?.type
      return type === 'json' ? (JSON.parse(value) as unknown) : value
    },
    put: async (
      key: string,
      value: string,
      options?: { expiration?: number; expirationTtl?: number },
    ) => {
      const { expiration, expirationTtl } = options ?? {}
      const expiresAt =
        expirationTtl === undefined
          ? (expiration ?? Infinity) * 1000
          : Date.now() + expirationTtl * 1000
      entries.set(key, { value, expiresAt })
    },
    delete: async (key: string) => {
      entries.delete(key)
    },
    list: async (options?: { prefix?: string }) => ({
      keys: [...entries.keys()]
        .filter((name) => name.startsWith(options?.prefix ?? '') && live(name) !== undefined)
        .map((name) => ({ name })),
      list_complete: true,
      cacheStatus: null,
    }),
  }
  return kv as unknown as KVNamespace
}
