import { onUnmounted } from 'vue'

/**
 * Manages timeouts and animation frames with automatic cleanup on unmount.
 */
export function useScheduler() {
  const timeouts = new Set<ReturnType<typeof setTimeout>>()
  let frameId: number | null = null

  function later(fn: () => void, ms: number) {
    const id = setTimeout(() => {
      timeouts.delete(id)
      fn()
    }, ms)
    timeouts.add(id)
    return () => {
      clearTimeout(id)
      timeouts.delete(id)
    }
  }

  function stopFrame() {
    if (frameId !== null) {
      cancelAnimationFrame(frameId)
      frameId = null
    }
  }

  function loop(fn: (elapsedMs: number) => boolean | void) {
    stopFrame()
    if (typeof performance === 'undefined')
      return
    const start = performance.now()
    const tick = (now: number) => {
      if (fn(now - start) === false) {
        frameId = null
        return
      }
      frameId = requestAnimationFrame(tick)
    }
    frameId = requestAnimationFrame(tick)
  }

  function stop() {
    timeouts.forEach(clearTimeout)
    timeouts.clear()
    stopFrame()
  }

  onUnmounted(stop)

  return { later, loop, stop, stopFrame }
}
