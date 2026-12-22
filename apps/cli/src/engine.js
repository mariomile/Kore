// The globals the indexer script finds in the engine (engine.rs), beyond the
// ones ECMAScript defines. `native` is the Rust half. Only what @kore/core
// uses while it indexes is here: a script that needs more fails by name.
;(native) => {
  const timers = []

  globalThis.setTimeout = (callback, delay = 0, ...args) => {
    timers.push({ at: Date.now() + delay, run: () => callback(...args) })
    return timers.length
  }

  const print = (...values) => native.log(values.map(String).join(' '))
  globalThis.console = { log: print, info: print, warn: print, error: print, debug: print }

  globalThis.TextEncoder = class TextEncoder {
    encode(text = '') {
      return new Uint8Array(native.utf8(String(text)))
    }
  }

  globalThis.crypto = {
    subtle: {
      digest: async (algorithm, bytes) => {
        if (algorithm !== 'SHA-256') throw new Error(`the engine has no ${algorithm} digest`)
        return new Uint8Array(native.sha256(Array.from(bytes))).buffer
      },
    },
  }

  // Absolute URLs only: the core never resolves one against a base.
  globalThis.URL = class URL {
    constructor(input) {
      const parts = native.parseUrl(String(input))
      if (parts === undefined) throw new TypeError(`Invalid URL: ${input}`)
      Object.assign(this, JSON.parse(parts))
    }
    toString() {
      return this.href
    }
    static canParse(input) {
      return native.parseUrl(String(input)) !== undefined
    }
  }

  // Runs the timer due first, waiting for it; false when there is none.
  return () => {
    if (timers.length === 0) return false
    const next = timers.reduce((first, timer) => (timer.at < first.at ? timer : first))
    timers.splice(timers.indexOf(next), 1)
    native.sleep(Math.max(0, next.at - Date.now()))
    next.run()
    return true
  }
}
