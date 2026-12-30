<script setup lang="ts">
import { computed, shallowRef, watch } from 'vue'
import TheaterStage from '../TheaterStage.vue'
import { useScheduler } from '../../composables/useScheduler'

interface Props {
  story?: boolean
  legacy?: boolean
  direction?: 'next' | 'prev' | 'fade'
}

const props = withDefaults(defineProps<Props>(), {
  story: false,
  legacy: false,
  direction: 'fade',
})

const comboKeys = ['Return', '⇧Return', '⌘Return']
const voiceSources = [
  { label: 'Mac 输入法', tip: 'Mac 收音，自动读取豆包或微信输入法的语音开关键。', color: '#0053dc' },
  { label: 'iPhone 听写', tip: '在系统键盘听写，核对后只传文字。', color: '#087d78' },
  { label: 'iPhone 麦克风 (Core Audio Tap)', tip: '手机加密传音，Mac 听写。需 macOS 14.2+ 并配置豆包或微信输入法。', color: '#6346c1' },
]

const waveBars = Array.from({ length: 19 }, (_, i) => ({
  delay: `-${i * 137}ms`,
  height: `${8 + 24 * Math.sin(i * 2) ** 2}px`,
}))

const { later } = useScheduler()

const voiceIndex = shallowRef(0)
const isCodex = shallowRef(true)
const otherSession = shallowRef(false)
const draftText = shallowRef('调整首页间距\n保留蓝色按钮')
const receivedText = shallowRef('等待输入…')
const statusText = shallowRef(props.legacy ? '点两个键，对比 Mac 收到的内容。' : '手机回车换行 · 长按 Return 选组合键')
const comboOpen = shallowRef(false)
const sending = shallowRef(false)
const flying = shallowRef(false)

let revision = 0
let cancelHold: (() => void) | null = null
let heldLong = false

const activeVoice = computed(() => voiceSources[voiceIndex.value] ?? voiceSources[0])
const sessionName = computed(() => (otherSession.value ? '手势优化' : '首页设计'))
const macAppTitle = computed(() => (isCodex.value ? `Codex · ${sessionName.value}` : '备忘录'))
const canSend = computed(() => !sending.value && draftText.value.trim().length > 0)

function sendKey(key: string) {
  receivedText.value = `⌨  ${key}`
  statusText.value = `Mac 收到 ${key} · 具体行为由前台应用决定`
}

function toggleApp() {
  isCodex.value = !isCodex.value
  receivedText.value = '等待输入…'
}

function toggleSession() {
  otherSession.value = !otherSession.value
  receivedText.value = '等待输入…'
}

function onDraftInput() {
  revision += 1
}

function sendDraft() {
  if (!canSend.value)
    return
  const text = draftText.value
  const sentRevision = revision
  sending.value = true
  flying.value = true
  statusText.value = '等待 Mac 确认粘贴…'
  later(() => {
    receivedText.value = text
    statusText.value = '已收到 .pasteResult · Mac 已执行粘贴'
    later(() => {
      if (sentRevision === revision)
        draftText.value = ''
      else
        statusText.value = '已收到 .pasteResult · 已保留新编辑的草稿'
      flying.value = false
      sending.value = false
    }, 750)
  }, 680)
}

function onReturnPointerDown() {
  heldLong = false
  cancelHold = later(() => {
    heldLong = true
    comboOpen.value = true
  }, 420)
}

function clearHold() {
  cancelHold?.()
  cancelHold = null
}

function onReturnClick(event: MouseEvent) {
  if (!heldLong || !event.detail)
    sendKey('Return')
  heldLong = false
}

function pickCombo(name: string) {
  comboOpen.value = false
  sendKey(name)
}

watch(() => props.legacy, (isLegacy) => {
  comboOpen.value = false
  receivedText.value = '等待输入…'
  statusText.value = isLegacy ? '点两个键，对比 Mac 收到的内容。' : '手机回车换行 · 长按 Return 选组合键'
})
</script>

<template>
  <TheaterStage
    :title="props.story ? '一个回车键的取舍' : '说完，先看一眼'"
    :copy="props.story
      ? '以前「排队」和「回车」可能发出同一个键。现在直接显示键名，是否排队由 Codex 决定。'
      : '长按语音键可切换来源。试试在手机草稿里换行，点纸飞机仅粘贴，长按回车选择组合键。'"
    :status="statusText"
    :transition-key="`writing-${props.story}-${props.legacy}`"
    :direction="props.direction"
  >
    <template #details-top>
      <slot name="details-top" />
    </template>

    <template #mac>
      <div class="yun-writing-editor">
        <b class="yun-writing-app">{{ macAppTitle }}</b>
        <div class="yun-received">{{ receivedText }}</div>
      </div>
    </template>

    <template #phone>
      <template v-if="props.legacy">
        <button type="button" class="yun-btn yun-btn-sm" @click="sendKey('Return')">排队</button>
        <button type="button" class="yun-btn yun-btn-sm" @click="sendKey('Return')">回车</button>
      </template>
      <template v-else>
        <span v-if="props.story" class="yun-phone-caption">手机草稿</span>
        <template v-else>
          <button type="button" class="yun-btn yun-btn-sm" @click="toggleApp">{{ isCodex ? 'Codex ⌄' : '备忘录 ⌄' }}</button>
          <button v-if="isCodex" type="button" class="yun-btn yun-btn-sm" @click="toggleSession">{{ sessionName }} ›</button>
        </template>
        <div class="yun-wave" :style="{ color: activeVoice.color }" aria-hidden="true">
          <i
            v-for="(bar, idx) in waveBars"
            :key="idx"
            class="yun-wave-bar"
            :style="{ '--delay': bar.delay, height: bar.height }"
          />
        </div>
        <div class="yun-keybox">
          <button
            type="button"
            class="yun-btn yun-btn-sm"
            @contextmenu.prevent
            @pointerdown="onReturnPointerDown"
            @pointerup="clearHold"
            @pointercancel="clearHold"
            @pointerleave="clearHold"
            @click="onReturnClick"
          >
            Return
          </button>
          <button
            type="button"
            class="yun-btn yun-btn-sm"
            aria-label="回车组合键"
            :aria-expanded="comboOpen"
            @click="comboOpen = !comboOpen"
          >
            ⌃
          </button>
          <div v-show="comboOpen" class="yun-combos">
            <button
              v-for="name in comboKeys"
              :key="name"
              type="button"
              class="yun-btn yun-btn-sm yun-combo-item"
              @click="pickCombo(name)"
            >
              {{ name }}
            </button>
          </div>
        </div>
      </template>
    </template>

    <template v-if="!props.legacy" #controls>
      <template v-if="!props.story">
        <select v-model="voiceIndex" class="yun-select" aria-label="语音来源">
          <option v-for="(item, idx) in voiceSources" :key="item.label" :value="idx">
            {{ item.label }}
          </option>
        </select>
        <small class="yun-source-tip">{{ activeVoice.tip }}</small>
      </template>

      <div class="yun-draft">
        <textarea
          v-model="draftText"
          class="yun-textarea"
          aria-label="手机草稿"
          rows="2"
          placeholder="输入多行草稿"
          @input="onDraftInput"
        />
        <button
          type="button"
          class="yun-btn yun-btn-primary yun-send-btn"
          :class="{ 'is-flying': flying }"
          :disabled="!canSend"
          aria-label="纸飞机发送草稿"
          @click="sendDraft"
        >
          <svg width="18" height="18" viewBox="0 0 24 24" aria-hidden="true">
            <path fill="currentColor" d="M1 11 23 1l-8 22-4-9 7-8-9 6Z" />
          </svg>
        </button>
      </div>
    </template>
  </TheaterStage>
</template>

<style scoped>
.yun-writing-editor {
  width: 84%;
  height: 80%;
  padding: 15px;
  border-radius: 13px;
  background: #fffffff2;
  border: 1px solid #fff;
  box-shadow: 0 9px 22px #17367530;
  text-align: left;
  color: var(--yun-ink);
}

.yun-writing-app {
  display: block;
  font-size: 12.5px;
}

.yun-received {
  margin-top: 10px;
  white-space: pre-wrap;
  overflow-wrap: anywhere;
  max-height: 84px;
  overflow: auto;
  font-size: 12.5px;
  line-height: 1.5;
  color: #244578;
}

.yun-phone-caption {
  font-size: 12px;
  color: var(--yun-muted);
}

.yun-wave {
  display: flex;
  gap: 2px;
  align-items: center;
  height: 36px;
}

.yun-wave-bar {
  width: 3px;
  border-radius: 3px;
  background: currentColor;
  animation: yun-voice 0.68s var(--delay) infinite alternate;
}

.yun-keybox {
  position: relative;
  display: flex;
  gap: 3px;
  align-items: center;
  user-select: none;
  -webkit-touch-callout: none;
}

.yun-combos {
  position: absolute;
  bottom: 112%;
  left: -6px;
  background: #fff;
  padding: 4px;
  border-radius: 14px;
  box-shadow: 0 6px 24px #1c40704d;
  display: grid;
  gap: 2px;
  z-index: 6;
  animation: yun-arrive 0.16s ease-out;
}

.yun-combo-item {
  box-shadow: none;
  width: 100%;
  justify-content: flex-start;
}

.yun-select {
  width: 100%;
  border-radius: 14px;
  border: 1px solid #c0d6ec;
  background: #fff;
  padding: 8px 11px;
  color: var(--yun-ink);
  font: inherit;
  font-size: 13.5px;
}

.yun-source-tip {
  font-size: 12px;
  color: #365578;
  width: 100%;
}

.yun-draft {
  width: 100%;
  display: flex;
  align-items: flex-end;
  gap: 8px;
  border-radius: 15px;
  border: 1px solid #c0d6ec;
  background: #fff;
  padding: 8px 9px;
}

.yun-textarea {
  resize: none;
  border: 0;
  outline: none;
  font: inherit;
  font-size: 13.5px;
  line-height: 1.5;
  flex: 1;
  min-width: 0;
  color: var(--yun-ink);
  background: transparent;
}

.yun-send-btn {
  padding: 9px;
  min-height: 36px;
  width: 36px;
  flex-shrink: 0;
}

.yun-send-btn.is-flying svg {
  animation: yun-send 0.68s both;
}

@media (max-width: 760px) {
  .yun-textarea {
    font-size: 16px;
  }
}
</style>
