// Init script: times every call that can force style or layout (geometry reads,
// focus, hit tests) and keeps the slow ones with the script that made them, so a
// forced layout in WebKit can be traced to its caller. Results in window.__reads.
;(() => {
  const reads = []
  window.__reads = reads
  const stack = () =>
    String(new Error().stack ?? '')
      .split('\n')
      .slice(2, 9)
      .map((line) => line.replace(/https?:\/\/[^/]+\/assets\//, '').replace(/@.*?([\w-]+\.js):(\d+):\d+/, '@$1:$2').trim())
      .join(' < ')
  const wrapMethod = (proto, name, label) => {
    const original = proto[name]
    if (typeof original !== 'function') return
    proto[name] = function (...args) {
      if (!window.__readsOn) return original.apply(this, args)
      const start = performance.now()
      const result = original.apply(this, args)
      const dur = performance.now() - start
      if (dur > 3) reads.push({ at: start, dur, what: `${label}.${name}`, stack: stack() })
      return result
    }
  }
  const wrapGetter = (proto, name, label) => {
    const descriptor = Object.getOwnPropertyDescriptor(proto, name)
    if (descriptor?.get === undefined) return
    Object.defineProperty(proto, name, {
      ...descriptor,
      get() {
        if (!window.__readsOn) return descriptor.get.call(this)
        const start = performance.now()
        const result = descriptor.get.call(this)
        const dur = performance.now() - start
        if (dur > 3) reads.push({ at: start, dur, what: `${label}.${name}`, stack: stack() })
        return result
      },
    })
  }
  for (const name of ['getBoundingClientRect', 'getClientRects', 'scrollIntoView', 'checkVisibility', 'animate', 'getAnimations']) wrapMethod(Element.prototype, name, 'Element')
  for (const name of ['focus', 'blur']) wrapMethod(HTMLElement.prototype, name, 'HTMLElement')
  for (const name of ['getBoundingClientRect', 'getClientRects']) wrapMethod(Range.prototype, name, 'Range')
  for (const name of ['elementFromPoint', 'elementsFromPoint', 'caretRangeFromPoint', 'caretPositionFromPoint']) wrapMethod(Document.prototype, name, 'Document')
  wrapMethod(window, 'getComputedStyle', 'window')
  for (const name of ['offsetTop', 'offsetLeft', 'offsetWidth', 'offsetHeight', 'offsetParent', 'innerText']) wrapGetter(HTMLElement.prototype, name, 'HTMLElement')
  for (const name of ['clientTop', 'clientLeft', 'clientWidth', 'clientHeight', 'scrollTop', 'scrollLeft', 'scrollWidth', 'scrollHeight']) wrapGetter(Element.prototype, name, 'Element')
  for (const name of ['getSelection']) wrapMethod(Document.prototype, name, 'Document')
  for (const name of ['addRange', 'removeAllRanges', 'collapse', 'setBaseAndExtent', 'extend']) wrapMethod(Selection.prototype, name, 'Selection')
})()
