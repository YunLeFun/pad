<script setup lang="ts">
import { computed, nextTick, onUnmounted, shallowRef, useTemplateRef, watch } from 'vue'
import SegmentedTabs from './SegmentedTabs.vue'
import PairingDemo from './demos/PairingDemo.vue'
import TouchpadDemo from './demos/TouchpadDemo.vue'
import CaretDemo from './demos/CaretDemo.vue'
import FocusDemo from './demos/FocusDemo.vue'
import WritingDemo from './demos/WritingDemo.vue'
import LiveViewDemo from './demos/LiveViewDemo.vue'
import SofaDemo from './demos/SofaDemo.vue'
import PacketSimDemo from './demos/PacketSimDemo.vue'
import { useReducedMotion } from '../composables/useReducedMotion'

export type ShowcaseKind = 'guide' | 'notes' | 'demo'

interface Props {
  kind: ShowcaseKind
  title: string
  docLink?: string
  docLabel?: string
}

const props = defineProps<Props>()
const open = defineModel<boolean>({ default: false })

const dialogRef = useTemplateRef<HTMLDialogElement>('dialog')
const closeRef = useTemplateRef<HTMLButtonElement>('closeBtn')
const reduced = useReducedMotion()

const activeTab = shallowRef(0)
const activeSub = shallowRef(0)
const direction = shallowRef<'next' | 'prev' | 'fade'>('fade')
const isClosing = shallowRef(false)
let openedByKeyboard = false

const tabLabelsMap: Record<ShowcaseKind, string[]> = {
  guide: ['首次配对', '触控三模式', '语音与草稿', '看屏与截屏'],
  notes: ['沙发与电视', '焦点导航', '传输通道', '回车键', '按需看屏'],
  demo: ['单指移动', '双指右键', '双指 / 边缘滚动', '编程手势 · Tab 补全'],
}

const subLabelsMap: Partial<Record<string, string[]>> = {
  'guide:1': ['指针', '光标', '焦点'],
  'notes:1': ['光标瞄准', '焦点四向跳框'],
  'notes:3': ['早期设计', '现在'],
}

const tabLabels = computed(() => tabLabelsMap[props.kind])
const subLabels = computed(() => subLabelsMap[`${props.kind}:${activeTab.value}`] ?? null)
const demoMode = computed(() => (['move', 'right', 'scroll', 'tab'] as const)[activeTab.value] ?? 'move')

watch(activeTab, (next, prev) => {
  direction.value = next > prev ? 'next' : 'prev'
  activeSub.value = 0
})

watch(activeSub, (next, prev) => {
  if (next !== prev)
    direction.value = next > prev ? 'next' : 'prev'
})

async function show(byKeyboard = false) {
  openedByKeyboard = byKeyboard
  activeTab.value = 0
  activeSub.value = 0
  direction.value = 'fade'
  isClosing.value = false
  open.value = true
  await nextTick()
  const el = dialogRef.value
  if (!el)
    return
  if (!el.open)
    el.showModal()
  el.scrollTop = 0
  if (openedByKeyboard) {
    const firstTab = el.querySelector<HTMLButtonElement>('.yun-tabs .yun-segment-btn[aria-pressed="true"]')
    ;(firstTab ?? closeRef.value)?.focus({ preventScroll: true })
  }
  else {
    el.focus({ preventScroll: true })
  }
}

function dismiss() {
  const el = dialogRef.value
  if (!el || !el.open || isClosing.value)
    return
  if (reduced.value) {
    el.close()
    open.value = false
    return
  }
  isClosing.value = true
  Promise.allSettled(el.getAnimations().map(anim => anim.finished)).then(() => {
    if (isClosing.value && el.open) {
      el.close()
      open.value = false
      isClosing.value = false
    }
  })
}

function onCancel(event: Event) {
  event.preventDefault()
  dismiss()
}

function onBackdropClick(event: MouseEvent) {
  const el = dialogRef.value
  if (!el || event.target !== el)
    return
  const rect = el.getBoundingClientRect()
  if (event.clientX < rect.left || event.clientX > rect.right || event.clientY < rect.top || event.clientY > rect.bottom)
    dismiss()
}

function onNativeClose() {
  if (dialogRef.value?.open)
    return
  open.value = false
  isClosing.value = false
}

onUnmounted(() => {
  if (dialogRef.value?.open)
    dialogRef.value.close()
})

defineExpose({ show, dismiss })
</script>

<template>
  <dialog
    :id="props.kind"
    ref="dialog"
    class="yun-dialog"
    :class="{ 'is-closing': isClosing }"
    tabindex="-1"
    :aria-labelledby="`${props.kind}-title`"
    @cancel="onCancel"
    @click="onBackdropClick"
    @close="onNativeClose"
  >
    <div class="yun-dialog-bar">
      <div class="yun-dialog-heading">
        <h2 :id="`${props.kind}-title`" class="yun-dialog-title">{{ props.title }}</h2>
        <a v-if="props.docLink" class="yun-doc-jump" :href="props.docLink">{{ props.docLabel || '完整文档' }} →</a>
      </div>
      <button ref="closeBtn" type="button" class="yun-dialog-close" aria-label="关闭" @click="dismiss">×</button>
    </div>

    <div v-if="open" class="yun-dialog-body">
      <div class="yun-tabs">
        <SegmentedTabs v-model="activeTab" :labels="tabLabels" :label="`切换${props.title}`" />
      </div>

      <template v-if="props.kind === 'guide'">
        <PairingDemo v-if="activeTab === 0" :direction="direction" />
        <template v-else-if="activeTab === 1">
          <TouchpadDemo v-if="activeSub === 0" mode="move" guide :direction="direction">
            <template v-if="subLabels" #details-top>
              <SegmentedTabs v-model="activeSub" :labels="subLabels" label="切换触控模式" compact />
            </template>
          </TouchpadDemo>
          <CaretDemo v-else-if="activeSub === 1" :direction="direction">
            <template v-if="subLabels" #details-top>
              <SegmentedTabs v-model="activeSub" :labels="subLabels" label="切换触控模式" compact />
            </template>
          </CaretDemo>
          <FocusDemo v-else :direction="direction">
            <template v-if="subLabels" #details-top>
              <SegmentedTabs v-model="activeSub" :labels="subLabels" label="切换触控模式" compact />
            </template>
          </FocusDemo>
        </template>
        <WritingDemo v-else-if="activeTab === 2" :direction="direction" />
        <LiveViewDemo v-else :direction="direction" />
      </template>

      <template v-else-if="props.kind === 'notes'">
        <SofaDemo v-if="activeTab === 0" :direction="direction" />
        <FocusDemo v-else-if="activeTab === 1" story :aiming="activeSub === 0" :direction="direction">
          <template v-if="subLabels" #details-top>
            <SegmentedTabs v-model="activeSub" :labels="subLabels" label="切换对比方式" compact />
          </template>
        </FocusDemo>
        <PacketSimDemo v-else-if="activeTab === 2" :direction="direction" />
        <WritingDemo v-else-if="activeTab === 3" story :legacy="activeSub === 0" :direction="direction">
          <template v-if="subLabels" #details-top>
            <SegmentedTabs v-model="activeSub" :labels="subLabels" label="切换对比版本" compact />
          </template>
        </WritingDemo>
        <LiveViewDemo v-else story :direction="direction" />
      </template>

      <template v-else>
        <TouchpadDemo :mode="demoMode" :direction="direction" />
      </template>
    </div>
  </dialog>
</template>

<style scoped>
.yun-dialog {
  width: min(880px, 94vw);
  max-width: none;
  max-height: 92svh;
  padding: 0;
  margin: auto;
  border: 1px solid #ffffffc9;
  border-radius: 30px;
  background: #f6fafff5;
  color: var(--yun-ink);
  box-shadow: var(--yun-shadow-lg);
  backdrop-filter: blur(24px) saturate(160%);
  -webkit-backdrop-filter: blur(24px) saturate(160%);
  overscroll-behavior: contain;
  --space: clamp(14px, 3vw, 30px);
}

.yun-dialog:focus {
  outline: none;
}

.yun-dialog[open] {
  display: flex;
  flex-direction: column;
  overflow: hidden;
  animation: yun-arrive 0.28s ease-out;
}

.yun-dialog::backdrop {
  background: #18366455;
  backdrop-filter: blur(10px);
  animation: yun-fade 0.25s;
}

.yun-dialog.is-closing {
  animation: yun-arrive 0.18s reverse both;
  pointer-events: none;
}

.yun-dialog.is-closing::backdrop {
  animation: yun-fade 0.18s reverse both;
}

.yun-dialog-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 18px var(--space);
  background: #f8fbffd9;
  backdrop-filter: blur(24px);
  flex-shrink: 0;
}

.yun-dialog-heading {
  display: flex;
  align-items: baseline;
  gap: 12px;
}

.yun-dialog-title {
  margin: 0;
  font-size: 24px;
  font-weight: 750;
  letter-spacing: -0.03em;
}

.yun-doc-jump {
  font-size: 13px;
  font-weight: 600;
  color: var(--yun-blue);
  text-decoration: none;
  opacity: 0.86;
}

.yun-doc-jump:hover {
  opacity: 1;
  text-decoration: underline;
}

.yun-dialog-close {
  width: 38px;
  height: 38px;
  padding: 0;
  border: 0;
  border-radius: 50%;
  background: #e4edf8;
  color: var(--yun-ink);
  font-size: 24px;
  font-weight: 400;
  line-height: 1;
  cursor: pointer;
  transition: background-color 0.16s ease, transform 0.16s ease;
}

.yun-dialog-close:hover {
  background: #d7e6f9;
  color: var(--yun-blue);
}

.yun-dialog-close:active {
  transform: scale(0.95);
}

.yun-dialog-close:focus-visible {
  outline: 3px solid var(--yun-blue);
  outline-offset: 2px;
}

.yun-dialog-body {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  padding: 0 var(--space) var(--space);
  display: flex;
  flex-direction: column;
}

.yun-tabs {
  margin-bottom: 20px;
  flex-shrink: 0;
}

@media (max-width: 760px) {
  .yun-dialog {
    border-radius: 23px;
  }

  .yun-dialog[open] {
    height: min(740px, 88svh);
  }

  #demo.yun-dialog[open] {
    height: min(636px, 84svh);
  }

  .yun-dialog-bar {
    padding-block: 12px;
  }

  .yun-dialog-title {
    font-size: 21px;
  }

  .yun-dialog-body {
    padding-bottom: 14px;
  }

  .yun-tabs {
    margin-bottom: 12px;
  }
}

@media (prefers-reduced-transparency: reduce), (prefers-contrast: more) {
  .yun-dialog,
  .yun-dialog-bar {
    background: #fff;
    backdrop-filter: none;
    -webkit-backdrop-filter: none;
  }

  .yun-dialog::backdrop {
    background: #526886;
    backdrop-filter: none;
  }
}
</style>
