import { defineConfig } from 'vite'

/**
 * Bundles the headless core (`src/headless/indexer-main.ts`) into one
 * self-contained script, `dist/kore-indexer.mjs`, that `kore index` and `kore
 * task` run on the JavaScript engine inside `kore`. There is no Node and no browser there, so
 * the build takes each dependency's worker variant, which needs neither.
 */
export default defineConfig({
  build: {
    ssr: 'src/headless/indexer-main.ts',
    outDir: 'dist',
    emptyOutDir: false,
    target: 'es2022',
    minify: false,
    rollupOptions: {
      output: { entryFileNames: 'kore-indexer.mjs', format: 'es' },
    },
  },
  ssr: { noExternal: true, target: 'webworker' },
})
