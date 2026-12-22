import { onMounted, onUnmounted, shallowRef } from 'vue'

/**
 * Reactive SSR-safe wrapper around prefers-reduced-motion.
 */
export function useReducedMotion() {
  const reduced = shallowRef(false)
  let query: MediaQueryList | null = null

  function sync() {
    if (query)
      reduced.value = query.matches
  }

  onMounted(() => {
    query = window.matchMedia('(prefers-reduced-motion: reduce)')
    sync()
    query.addEventListener('change', sync)
  })

  onUnmounted(() => {
    query?.removeEventListener('change', sync)
  })

  return reduced
}
