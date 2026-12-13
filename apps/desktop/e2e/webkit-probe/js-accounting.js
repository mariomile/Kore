// Init script: times every script entry point (rAF, timers, message tasks,
// event listeners, observers) so a frame's time can be split into scripts
// and engine work (style, layout, paint). Results in window.__js.
;(() => {
  const log = []
  window.__js = log
  window.__jsOn = false
  const label = (fn) => {
    if (typeof fn !== 'function') return String(fn)
    const name = fn.name
    const text = Function.prototype.toString.call(fn).replace(/\s+/g, ' ').slice(0, 70)
    return name ? `${name} ${text.slice(0, 40)}` : text
  }
  let depth = 0
  const timed = (kind, fn, detail) =>
    function (...args) {
      if (!window.__jsOn || depth > 0) return fn.apply(this, args)
      depth += 1
      const start = performance.now()
      try {
        return fn.apply(this, args)
      } finally {
        depth -= 1
        const end = performance.now()
        const entry = { kind, start, dur: end - start, what: detail ?? label(fn) }
        // Work the callback queued as microtasks (React's sync renders) runs after it returns.
        queueMicrotask(() => {
          entry.dur = performance.now() - start
          if (entry.dur > 0.3) log.push(entry)
        })
      }
    }
  const raf = window.requestAnimationFrame.bind(window)
  window.requestAnimationFrame = (cb) => raf(timed('raf', cb))
  const timeout = window.setTimeout.bind(window)
  window.setTimeout = (cb, ms, ...rest) => (typeof cb === 'function' ? timeout(timed(`timeout(${ms ?? 0})`, cb), ms, ...rest) : timeout(cb, ms, ...rest))
  const OriginalMessageChannel = window.MessageChannel
  window.MessageChannel = class extends OriginalMessageChannel {
    constructor() {
      super()
      for (const port of [this.port1, this.port2]) {
        let handler = null
        Object.defineProperty(port, 'onmessage', {
          configurable: true,
          get: () => handler,
          set: (fn) => {
            handler = fn
            const proto = Object.getOwnPropertyDescriptor(MessagePort.prototype, 'onmessage')
            proto.set.call(port, typeof fn === 'function' ? timed('message', fn) : fn)
          },
        })
      }
    }
  }
  for (const name of ['ResizeObserver', 'MutationObserver', 'IntersectionObserver']) {
    const Original = window[name]
    if (Original === undefined) continue
    window[name] = class extends Original {
      constructor(cb, options) {
        super(timed(name, cb), options)
      }
    }
  }
  const wrapped = new WeakMap()
  const add = EventTarget.prototype.addEventListener
  const remove = EventTarget.prototype.removeEventListener
  EventTarget.prototype.addEventListener = function (type, listener, options) {
    if (typeof listener !== 'function') return add.call(this, type, listener, options)
    let byType = wrapped.get(listener)
    if (byType === undefined) {
      byType = new Map()
      wrapped.set(listener, byType)
    }
    let fn = byType.get(type)
    if (fn === undefined) {
      fn = timed(`on:${type}`, listener)
      byType.set(type, fn)
    }
    return add.call(this, type, fn, options)
  }
  EventTarget.prototype.removeEventListener = function (type, listener, options) {
    const fn = typeof listener === 'function' ? wrapped.get(listener)?.get(type) : undefined
    return remove.call(this, type, fn ?? listener, options)
  }
})()
