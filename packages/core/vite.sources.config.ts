import { defineConfig } from 'vite'

/**
 * Bundles `kore sources` (`src/headless/sources-main.ts`) into one
 * self-contained Node script, `dist/kore-sources.mjs`. Every dependency is
 * inlined so the script needs only Node itself.
 */
export default defineConfig({
  build: {
    ssr: 'src/headless/sources-main.ts',
    outDir: 'dist',
    emptyOutDir: false,
    target: 'node22',
    minify: false,
    rollupOptions: {
      output: { entryFileNames: 'kore-sources.mjs', format: 'es' },
    },
  },
  ssr: { noExternal: true, target: 'node' },
})
