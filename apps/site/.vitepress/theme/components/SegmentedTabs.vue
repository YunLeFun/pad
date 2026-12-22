<script setup lang="ts">
import { useTemplateRef } from 'vue'

interface Props {
  labels: string[]
  label?: string
  compact?: boolean
}

const props = withDefaults(defineProps<Props>(), {
  label: '切换选项',
  compact: false,
})

const active = defineModel<number>({ required: true })
const buttonRefs = useTemplateRef<HTMLButtonElement[]>('buttons')

function onKeydown(index: number, event: KeyboardEvent) {
  const delta = { ArrowRight: 1, ArrowLeft: -1, ArrowUp: -1, ArrowDown: 1 }[event.key]
  if (!delta)
    return
  event.preventDefault()
  const next = (index + delta + props.labels.length) % props.labels.length
  active.value = next
  buttonRefs.value?.[next]?.focus()
}
</script>

<template>
  <div
    class="yun-segments"
    :class="{ 'is-compact': props.compact, 'is-quad': props.labels.length === 4 }"
    role="group"
    :aria-label="props.label"
    :style="{ '--count': props.labels.length, '--index': active }"
  >
    <button
      v-for="(item, index) in props.labels"
      ref="buttons"
      :key="item"
      type="button"
      class="yun-segment-btn"
      :aria-pressed="active === index"
      @click="active = index"
      @keydown="onKeydown(index, $event)"
    >
      {{ item }}
    </button>
  </div>
</template>

<style scoped>
.yun-segments {
  position: relative;
  display: grid;
  grid-template-columns: repeat(var(--count), 1fr);
  background: #e4edf9;
  border-radius: 32px;
  padding: 4px;
  width: 100%;
  flex-shrink: 0;
  box-shadow: inset 0 1px 3px #134b9e12;
}

.yun-segments::before {
  content: '';
  position: absolute;
  inset: 4px auto 4px 4px;
  width: calc((100% - 8px) / var(--count));
  transform: translateX(calc(var(--index) * 100%));
  background: #fff;
  border-radius: 28px;
  box-shadow: 0 2px 7px #17477a21;
  transition: transform 0.32s cubic-bezier(0.2, 0.85, 0.24, 1.12);
}

.yun-segment-btn {
  position: relative;
  min-height: 36px;
  padding: 6px 4px;
  border: 0;
  border-radius: 28px;
  background: none;
  color: #40536e;
  font: inherit;
  font-size: 13.5px;
  font-weight: 600;
  cursor: pointer;
  white-space: nowrap;
  transition: color 0.18s ease;
}

.yun-segment-btn:hover,
.yun-segment-btn[aria-pressed='true'] {
  color: var(--yun-blue);
}

.yun-segment-btn:focus-visible {
  outline: 3px solid var(--yun-blue);
  outline-offset: 2px;
  z-index: 2;
}

.is-compact .yun-segment-btn {
  min-height: 34px;
  font-size: 13px;
}

@media (max-width: 760px) {
  .yun-segments {
    border-radius: 18px;
  }

  .yun-segment-btn {
    font-size: 12.5px;
    padding-inline: 2px;
  }

  .is-quad.yun-segments {
    grid-template-columns: repeat(2, 1fr);
    gap: 2px;
  }

  .is-quad.yun-segments::before {
    display: none;
  }

  .is-quad .yun-segment-btn[aria-pressed='true'] {
    background: #fff;
    box-shadow: 0 2px 7px #17477a21;
  }
}
</style>
