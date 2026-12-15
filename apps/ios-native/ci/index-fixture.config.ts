import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { defineConfig } from 'vitest/config'

const here = path.dirname(fileURLToPath(import.meta.url))

/**
 * Writes what Kore's own indexer answers about the vaults of
 * `index-fixture.ts` to `KoreNativeTests/Fixtures/vault-index.json`, which
 * `VaultIndexParityTests` holds the app's index to. From the repository root:
 *
 *   pnpm exec vitest run --config apps/ios-native/ci/index-fixture.config.ts
 *
 * `KORE_CORE` names another checkout's `packages/core/src`.
 */
export default defineConfig({
  resolve: {
    alias: {
      '#core': process.env['KORE_CORE'] ?? path.resolve(here, '../../../packages/core/src'),
    },
  },
  test: { root: here, include: ['index-fixture.ts'], environment: 'node' },
})
