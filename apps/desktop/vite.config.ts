import { fileURLToPath } from 'node:url'
import { defineConfig } from 'vite'
import tailwindcss from '@tailwindcss/vite'
// The single version source; tauri.conf.json's `version` also points here.
import pkg from './package.json' with { type: 'json' }
import react, { reactCompilerPreset } from '@vitejs/plugin-react'
import babel from '@rolldown/plugin-babel'

const host: string | undefined = process.env.TAURI_DEV_HOST

// https://vite.dev/config/
export default defineConfig(({ mode }) => ({
  plugins: [
    react(),
    babel({
      presets: [reactCompilerPreset()],
    }),

    tailwindcss(),
  ],

  define: {
    __KORE_VERSION__: JSON.stringify(pkg.version),
    // `vite build --mode bench`: the production bundle (minified, React's
    // production build) that still carries the in-browser dev bridge, so the
    // performance gate (e2e/perf-gate.mjs) drives the real app over a seeded
    // vault. Every other build keeps Vite's own value.
    ...(mode === 'bench' ? { 'import.meta.env.DEV': 'true' } : {}),
  },

  build: {
    // If the target is below Safari 17.5, Lightning CSS downlevels `light-dark()` to a broken polyfill.
    cssTarget: 'safari17.5',
    // No source maps: Tauri embeds every file in dist/ into the app binary,
    // and the maps were 4x the size of the code they describe (~10 MB of a
    // release binary, read by nothing). For profiling a production bundle,
    // build with `vite build --sourcemap hidden`.
    sourcemap: false,
  },

  resolve: {
    alias: {
      '@': fileURLToPath(new URL('./src', import.meta.url)),
    },
  },

  // Expose the Tauri CLI's build-time TAURI_ENV_* vars (e.g. the target
  // platform, which gates desktop-only surfaces like the updater).
  envPrefix: ['VITE_', 'TAURI_ENV_'],

  // The dev bridge's SQLite (dev-only, behind `?platform=ios`) locates its
  // .wasm relative to its own module URL; esbuild pre-bundling would relocate
  // the module into .vite/deps and break that lookup.
  optimizeDeps: {
    exclude: ['@sqlite.org/sqlite-wasm'],
    // Base UI ships one entry point per component and Vite pre-bundles each
    // subpath as its own chunk, discovered from the import graph. A subpath
    // that only appears behind an interaction is discovered *late*, and the
    // re-optimization hands that chunk a second copy of React — "Invalid hook
    // call" the first time a right-click mounts the menu. Declaring it keeps
    // it in the first pass with everything else.
    include: ['@base-ui/react/context-menu'],
  },

  // Vite options tailored for Tauri development, applied in `tauri dev`/`tauri build`.
  //
  // 1. prevent Vite from obscuring Rust errors
  clearScreen: false,
  // 2. Tauri expects a fixed port; fail if it is not available
  server: {
    port: 1420,
    strictPort: true,
    host: host || false,
    watch: {
      // 3. tell Vite to ignore watching `src-tauri`
      ignored: ['**/src-tauri/**'],
    },
    forwardConsole: {
      unhandledErrors: true,
      logLevels: ['error', 'warn', 'info', 'log', 'debug'],
    },
  },
}))
