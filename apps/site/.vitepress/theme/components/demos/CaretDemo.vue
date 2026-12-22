<script setup lang="ts">
import { onMounted, shallowRef, watch } from 'vue'
import TheaterStage from '../TheaterStage.vue'
import { useReducedMotion } from '../../composables/useReducedMotion'
import { useScheduler } from '../../composables/useScheduler'

interface Props {
  direction?: 'next' | 'prev' | 'fade'
}

const props = withDefaults(defineProps<Props>(), {
  direction: 'fade',
})

const line = 'Hello YunPad Mac'
const wordStops = [6, 13, line.length]
const caretIndex = shallowRef(0)
const statusText = shallowRef('自动演示 · 单指逐字移动')

const reduced = useReducedMotion()
const { loop, stop } = useScheduler()

function advance(word: boolean) {
  caretIndex.value = word
    ? wordStops.find(stopPos => stopPos > caretIndex.value) ?? 0
    : (caretIndex.value + 1) % (line.length + 1)
  statusText.value = word ? '双指 · 按词跳转' : '单指 · 逐字移动'
}

function startLoop() {
  if (reduced.value)
    return
  let last = 0
  loop((elapsed) => {
    const tick = Math.floor(elapsed / 640)
    if (tick !== last) {
      advance(tick % 8 >= 4)
      last = tick
    }
  })
}

function stepManual(word: boolean) {
  stop()
  advance(word)
}

onMounted(startLoop)
watch(reduced, (isReduced) => {
  if (isReduced)
    stop()
  else
    startLoop()
})
</script>

<template>
  <TheaterStage
    title="把光标移到字间"
    copy="单指逐字微调，双指按词跳转。试着切换步长，看插入点落在哪里。"
    :status="statusText"
    transition-key="caret"
    :direction="props.direction"
  >
    <template #details-top>
      <slot name="details-top" />
    </template>

    <template #mac>
      <div class="yun-editor">
        <b class="yun-editor-label">文本编辑</b>
        <pre class="yun-editor-pre">{{ line }}<i class="yun-caret" :style="{ left: `${caretIndex}ch` }" /></pre>
      </div>
    </template>

    <template #phone>
      <span class="yun-phone-label">光标</span>
      <button type="button" class="yun-btn yun-btn-sm" @click="stepManual(false)">单指 →</button>
      <button type="button" class="yun-btn yun-btn-sm" @click="stepManual(true)">双指 →</button>
    </template>
  </TheaterStage>
</template>

<style scoped>
.yun-editor {
  width: 84%;
  height: 80%;
  padding: 16px;
  border-radius: 13px;
  background: #fffffff2;
  border: 1px solid #fff;
  box-shadow: 0 9px 22px #17367530;
  text-align: left;
  color: var(--yun-ink);
}

.yun-editor-label {
  display: block;
  font-size: 12.5px;
  color: var(--yun-subtle);
}

.yun-editor-pre {
  position: relative;
  margin: 14px 0 0;
  font: 14px/1.6 var(--yun-mono);
  text-align: left;
  white-space: pre;
}

.yun-caret {
  position: absolute;
  top: 0.1em;
  height: 1.4em;
  width: 2px;
  background: var(--yun-blue);
  transition: left 0.18s ease;
}

.yun-phone-label {
  font-size: 12.5px;
  font-weight: 600;
}

@media (max-width: 560px) {
  .yun-editor-pre {
    font-size: 12.5px;
  }
}
</style>
