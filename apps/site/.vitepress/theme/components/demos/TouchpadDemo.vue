<script setup lang="ts">
import { computed, onMounted, shallowRef, useTemplateRef, watch } from 'vue'
import TheaterStage from '../TheaterStage.vue'
import { useReducedMotion } from '../../composables/useReducedMotion'
import { useScheduler } from '../../composables/useScheduler'

export type GestureMode = 'move' | 'right' | 'scroll' | 'tab'

interface Props {
  mode: GestureMode
  guide?: boolean
  direction?: 'next' | 'prev' | 'fade'
}

const props = withDefaults(defineProps<Props>(), {
  guide: false,
  direction: 'fade',
})

const files = ['设计稿', '旅行照片', '项目手记', '云板原型', '发布清单', '周末计划', '灵感速写', '录音片段', '下载项目']
const titles: Record<GestureMode, string> = {
  move: '单指移动',
  right: '双指右键',
  scroll: '双指 / 边缘滚动',
  tab: '编程手势 · Tab 补全',
}
const hints: Record<GestureMode, string> = {
  move: '在模拟手机触控区拖动，观察 Mac 指针如何跟随指尖。',
  right: '双指同时轻点，打开右键菜单。用鼠标时单击触控区即可模拟。',
  scroll: '双指上下滑动，或从左右边缘单指起滑。鼠标可在触控区拖动。',
  tab: '开启编程手势后，按住一指至少 0.2 秒，再用另一指轻点右侧发送 Tab。鼠标可点击右侧模拟。',
}

const clamp = (value: number, max = 100) => Math.max(0, Math.min(value, max))

const padRef = useTemplateRef<HTMLButtonElement>('pad')
const listRef = useTemplateRef<HTMLDivElement>('list')
const reduced = useReducedMotion()
const { loop, later, stop } = useScheduler()

const isCode = computed(() => props.mode === 'tab')
const displayTitle = computed(() => props.guide ? '指尖带动指针' : titles[props.mode])
const displayCopy = computed(() => hints[props.mode])

const pointerX = shallowRef(40)
const pointerY = shallowRef(50)
const finger1X = shallowRef(40)
const finger1Y = shallowRef(50)
const trailX = shallowRef(40)
const trailY = shallowRef(50)
const finger2X = shallowRef(68)
const finger2Y = shallowRef(50)
const showSecond = shallowRef(false)
const pressFirst = shallowRef(false)
const pressSecond = shallowRef(false)
const menuOpen = shallowRef(false)
const codeCompleted = shallowRef(false)
const scrollOffset = shallowRef(0)
const smoothScroll = shallowRef(false)
const autoPlaying = shallowRef(true)
const userWantsAuto = shallowRef(true)
const statusText = shallowRef('自动演示中 · 触碰即可接管')

const contacts = new Map<number, { a: number, b: number }>()
let startInfo = { a: 0, b: 0, time: 0, edge: false }
let velocity = 0
let completed = false

function setFingers(a: number, b: number, pair = false) {
  trailX.value = finger1X.value
  trailY.value = finger1Y.value
  finger1X.value = a
  finger1Y.value = b
  showSecond.value = pair
  finger2X.value = clamp(a + 28, 92)
  finger2Y.value = b
}

function movePointer(a: number, b: number) {
  pointerX.value = clamp(a, 92)
  pointerY.value = clamp(b, 86)
  setFingers(pointerX.value, pointerY.value)
}

function setScroll(value: number) {
  const listEl = listRef.value
  const parentEl = listEl?.parentElement
  const maxOffset = listEl && parentEl ? Math.max(0, listEl.offsetHeight - parentEl.clientHeight) : 155
  scrollOffset.value = clamp(value, maxOffset)
}

function triggerTap(on: boolean) {
  pressSecond.value = on
  if (isCode.value)
    codeCompleted.value = on
  else
    menuOpen.value = on
}

function play(enabled: boolean) {
  stop()
  autoPlaying.value = enabled
  statusText.value = enabled ? '自动演示中 · 触碰即可接管' : '手动体验 · 可随时继续演示'
  if (!enabled)
    return
  menuOpen.value = false
  codeCompleted.value = false
  smoothScroll.value = false
  pressFirst.value = false
  pressSecond.value = false
  if (reduced.value) {
    runSample(props.mode)
    return
  }
  loop((elapsed) => {
    const t = (elapsed % 3400) / 3400
    const wave = Math.cos(t * Math.PI * 2)
    if (props.mode === 'move') {
      movePointer(46 - 29 * wave, 48 + 26 * Math.sin(t * Math.PI * 2))
    }
    else if (props.mode === 'scroll') {
      setFingers(33, 48 + 30 * wave, true)
      setScroll(95 * (1 - wave))
    }
    else {
      setFingers(34, 55, !isCode.value || (t > 0.25 && t < 0.48))
      pressFirst.value = !isCode.value && t > 0.25 && t < 0.48
      triggerTap(t > 0.3 && t < 0.86)
    }
  })
}

function runSample(kind: GestureMode = props.mode) {
  play(false)
  menuOpen.value = false
  setFingers(34, 50, kind !== 'move')
  if (kind === 'move') {
    movePointer(pointerX.value > 50 ? 25 : 70, 42)
  }
  else if (kind === 'scroll') {
    smoothScroll.value = true
    setScroll(scrollOffset.value > 90 ? 0 : 155)
    later(() => {
      smoothScroll.value = false
    }, 560)
  }
  else {
    triggerTap(true)
    statusText.value = isCode.value ? '已发送 Tab · 补全代码' : '已打开右键菜单'
    later(() => triggerTap(false), 1650)
  }
}

function toggleAuto() {
  userWantsAuto.value = !autoPlaying.value
  play(userWantsAuto.value)
}

function getPoint(event: PointerEvent) {
  const el = padRef.value
  if (!el)
    return { a: 50, b: 50 }
  const rect = el.getBoundingClientRect()
  return {
    a: clamp(((event.clientX - rect.left) / rect.width) * 100),
    b: clamp(((event.clientY - rect.top) / rect.height) * 100),
  }
}

function onPointerDown(event: PointerEvent) {
  play(false)
  padRef.value?.setPointerCapture(event.pointerId)
  const p = getPoint(event)
  if (!contacts.size) {
    startInfo = { ...p, time: performance.now(), edge: false }
    velocity = 0
    completed = false
    triggerTap(false)
    smoothScroll.value = false
    setFingers(p.a, p.b)
  }
  contacts.set(event.pointerId, p)
  if (props.mode === 'move')
    movePointer(p.a, p.b)
  if (props.mode === 'scroll' && event.pointerType === 'touch' && (p.a < 18 || p.a > 82))
    startInfo.edge = true
  if (contacts.size === 2) {
    showSecond.value = true
    finger2X.value = p.a
    finger2Y.value = p.b
    if (props.mode === 'right' || (isCode.value && p.a > startInfo.a && performance.now() - startInfo.time >= 200))
      completed = true
  }
  if (event.pointerType !== 'touch') {
    if (props.mode === 'right' || (isCode.value && p.a > 50))
      completed = true
    if (props.mode === 'scroll')
      startInfo.edge = true
  }
}

function onPointerMove(event: PointerEvent) {
  const prev = contacts.get(event.pointerId)
  if (!prev)
    return
  const p = getPoint(event)
  contacts.set(event.pointerId, p)
  if (props.mode === 'move') {
    movePointer(p.a, p.b)
  }
  else {
    const firstKey = contacts.keys().next().value
    if (event.pointerId === firstKey) {
      finger1X.value = p.a
      finger1Y.value = p.b
    }
    else {
      finger2X.value = p.a
      finger2Y.value = p.b
    }
  }
  if (props.mode === 'scroll' && (startInfo.edge || contacts.size === 2)) {
    velocity = (prev.b - p.b) * (contacts.size === 2 ? 1.5 : 3)
    setScroll(scrollOffset.value + velocity)
  }
}

function onPointerUp(event: PointerEvent) {
  contacts.delete(event.pointerId)
  if (completed && event.type === 'pointerup') {
    completed = false
    runSample(props.mode)
  }
  if (contacts.size)
    return
  if (event.type === 'pointercancel')
    completed = false
  if (props.mode === 'scroll' && velocity) {
    loop(() => {
      setScroll(scrollOffset.value + velocity)
      velocity *= 0.89
      return Math.abs(velocity) > 0.2
    })
  }
  if (userWantsAuto.value && !autoPlaying.value && !reduced.value)
    later(() => play(true), 2600)
}

function onKeydown(event: KeyboardEvent) {
  if (!event.key.startsWith('Arrow'))
    return
  event.preventDefault()
  if (props.mode !== 'move') {
    runSample(props.mode)
    return
  }
  play(false)
  movePointer(
    pointerX.value + (event.key === 'ArrowLeft' ? -10 : event.key === 'ArrowRight' ? 10 : 0),
    pointerY.value + (event.key === 'ArrowUp' ? -10 : event.key === 'ArrowDown' ? 10 : 0),
  )
}

function onPadClick(event: MouseEvent) {
  if (!event.detail)
    runSample(props.mode)
}

onMounted(() => {
  play(true)
})

watch(() => props.mode, () => {
  contacts.clear()
  scrollOffset.value = 0
  userWantsAuto.value = true
  play(true)
})
</script>

<template>
  <TheaterStage
    :title="displayTitle"
    :copy="displayCopy"
    :status="statusText"
    :transition-key="`touchpad-${props.mode}`"
    :direction="props.direction"
  >
    <template #details-top>
      <slot name="details-top" />
    </template>

    <template #mac>
      <div v-if="isCode" class="yun-code-editor">
        <b class="yun-code-lang">Swift</b>
        <pre class="yun-code-pre" :class="{ 'is-complete': codeCompleted }">let pad = "云板"
pri<span class="yun-code-ghost">nt(pad)</span></pre>
      </div>
      <template v-else>
        <div class="yun-files">
          <div
            ref="list"
            class="yun-files-list"
            :class="{ 'is-smooth': smoothScroll }"
            :style="{ transform: `translateY(${-scrollOffset}px)` }"
          >
            <div v-for="file in files" :key="file" class="yun-file-row">{{ file }}</div>
          </div>
        </div>
        <svg
          class="yun-cursor"
          :style="{ left: `${pointerX}%`, top: `${pointerY}%` }"
          viewBox="0 0 22 28"
          aria-hidden="true"
        >
          <path fill="#091427" stroke="#fff" stroke-width="1.6" d="M2 2v21l6-6 4 9 5-2-4-9h8Z" />
        </svg>
        <div v-show="menuOpen" class="yun-context-menu">
          <div>打开</div>
          <div>复制</div>
          <div>显示简介</div>
        </div>
      </template>
    </template>

    <template #phone>
      <b class="yun-pad-title">触控板</b>
      <button
        ref="pad"
        type="button"
        class="yun-surface"
        aria-label="模拟触控板，按方向键或回车试用"
        @pointerdown="onPointerDown"
        @pointermove="onPointerMove"
        @pointerup="onPointerUp"
        @pointercancel="onPointerUp"
        @keydown="onKeydown"
        @click="onPadClick"
      >
        <em class="yun-finger-trail" :style="{ left: `${trailX}%`, top: `${trailY}%` }" />
        <i
          class="yun-finger"
          :class="{ 'is-pressed': pressFirst }"
          :style="{ left: `${finger1X}%`, top: `${finger1Y}%` }"
        />
        <i
          v-show="showSecond"
          class="yun-finger"
          :class="{ 'is-pressed': pressSecond }"
          :style="{ left: `${finger2X}%`, top: `${finger2Y}%` }"
        />
      </button>
    </template>

    <template #controls>
      <template v-if="props.guide">
        <button type="button" class="yun-btn" @click="runSample('right')">双指右键</button>
        <button type="button" class="yun-btn" @click="runSample('scroll')">滚动</button>
      </template>
      <button type="button" class="yun-btn yun-btn-primary" @click="toggleAuto">
        {{ autoPlaying ? '暂停演示' : reduced ? '再试一次' : '继续演示' }}
      </button>
    </template>
  </TheaterStage>
</template>

<style scoped>
.yun-code-editor {
  width: 84%;
  height: 80%;
  padding: 16px;
  border-radius: 13px;
  background: #fffffff2;
  border: 1px solid #fff;
  box-shadow: 0 9px 22px #17367530;
  display: block;
  text-align: left;
  color: var(--yun-ink);
}

.yun-code-lang {
  display: block;
  font-size: 12.5px;
  color: var(--yun-subtle);
}

.yun-code-pre {
  display: block;
  width: 100%;
  margin: 12px 0 0;
  font: 14px/1.65 var(--yun-mono);
  text-align: left;
  white-space: pre;
}

.yun-code-ghost {
  color: #778ca8;
  border-radius: 4px;
  transition: color 0.18s ease, background-color 0.18s ease;
}

.yun-code-pre.is-complete .yun-code-ghost {
  color: var(--yun-blue);
  background: #dbeaff;
}

.yun-files {
  width: 78%;
  height: 80%;
  border-radius: 13px;
  background: #fffffff2;
  border: 1px solid #fff;
  box-shadow: 0 9px 22px #17367530;
  overflow: hidden;
  text-align: left;
  color: var(--yun-ink);
}

.yun-files-list.is-smooth {
  transition: transform 0.55s ease-out;
}

.yun-file-row {
  line-height: 33px;
  padding: 0 14px;
  font-size: 13px;
}

.yun-file-row:nth-child(odd) {
  background: #e6f1ff;
}

.yun-file-row::before {
  content: '';
  display: inline-block;
  width: 16px;
  height: 12px;
  margin-right: 9px;
  vertical-align: middle;
  border-radius: 3px;
  background: linear-gradient(#77d5ff, #179ef7);
  box-shadow: 0 -2px #89d9ff;
}

.yun-context-menu {
  position: absolute;
  left: 48%;
  top: 34%;
  width: 42%;
  border-radius: 12px;
  background: #fffffff7;
  border: 1px solid #fff;
  box-shadow: 0 9px 22px #17367536;
  text-align: left;
  line-height: 1.85;
  font-size: 12px;
  padding: 6px 12px;
  animation: yun-arrive 0.18s ease-out;
  z-index: 5;
}

.yun-pad-title {
  font-size: 12.5px;
}

.yun-surface {
  position: relative;
  width: 100%;
  height: 138px;
  padding: 0;
  border: 0;
  touch-action: none;
  cursor: crosshair;
  overflow: hidden;
  border-radius: 15px;
  background: radial-gradient(#8bb7ec 1px, transparent 1px) 50% 50% / 12px 12px, #d7eaff;
  box-shadow: inset 0 2px 4px #135ccc25, inset 0 0 0 1px #70a8f8;
}

.yun-surface:focus-visible {
  outline: 3px solid var(--yun-blue);
  outline-offset: 2px;
}

.yun-finger,
.yun-finger-trail {
  position: absolute;
  width: 24px;
  height: 24px;
  border-radius: 50%;
  background: #0a74f9c9;
  border: 2px solid #fff;
  transform: translate(-50%, -50%);
  box-shadow: 0 0 0 5px #007bff30;
  pointer-events: none;
}

.yun-finger-trail {
  opacity: 0.32;
  transition: left 0.14s ease, top 0.14s ease;
  z-index: 0;
}

.yun-finger {
  z-index: 1;
}

.yun-finger.is-pressed {
  transform: translate(-50%, -50%) scale(0.78);
}

@media (max-width: 560px) {
  .yun-code-pre {
    font-size: 12.5px;
  }
}
</style>
