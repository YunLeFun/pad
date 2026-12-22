<script setup lang="ts">
import { computed, nextTick, onMounted, shallowRef, useTemplateRef, watch } from 'vue'
import TheaterStage from '../TheaterStage.vue'

interface Props {
  story?: boolean
  aiming?: boolean
  direction?: 'next' | 'prev' | 'fade'
}

const props = withDefaults(defineProps<Props>(), {
  story: false,
  aiming: false,
  direction: 'fade',
})

const sheetRef = useTemplateRef<HTMLDivElement>('sheet')
const cancelRef = useTemplateRef<HTMLButtonElement>('cancelBtn')
const allowRef = useTemplateRef<HTMLButtonElement>('allowBtn')
const inputRef = useTemplateRef<HTMLInputElement>('inputEl')

const focusIndex = shallowRef(0)
const exited = shallowRef(false)
const hitAllow = shallowRef(false)
const hitCancel = shallowRef(false)
const statusText = shallowRef(props.aiming ? '在画面上移动并点击「允许」' : '已选中「取消」')
const aimX = shallowRef(26)
const aimY = shallowRef(36)
const ringStyle = shallowRef<Record<string, string>>({})

const title = computed(() => (props.story ? '像电视遥控器一样点按钮' : '让蓝框替你瞄准'))
const copy = computed(() =>
  props.story
    ? '从沙发上看，小指针很容易滑过「允许」。切到焦点模式，按一次 → 再按确认，两下就够了。'
    : '辅助功能会找到前台窗口里的控件。用方向键移动蓝框，按确认激活选项，也能一步直达输入框。',
)

function getTargetEl(index: number): HTMLElement | null {
  if (index === 0)
    return cancelRef.value
  if (index === 1)
    return allowRef.value
  if (index === 2 && !props.story)
    return inputRef.value
  return null
}

async function updateRing() {
  await nextTick()
  const parent = sheetRef.value
  const target = getTargetEl(focusIndex.value)
  if (!parent || !target)
    return
  ringStyle.value = {
    left: `${(100 * target.offsetLeft) / parent.clientWidth}%`,
    top: `${target.offsetTop}px`,
    width: `${(100 * target.offsetWidth) / parent.clientWidth}%`,
    height: `${target.offsetHeight}px`,
  }
}

function selectTarget(next: number) {
  focusIndex.value = next
  updateRing()
  statusText.value = next === 2 ? '已选中输入框' : `已选中「${next === 1 ? '允许' : '取消'}」`
}

function confirmFocus() {
  if (focusIndex.value === 2 && inputRef.value) {
    inputRef.value.focus()
    statusText.value = '输入框已聚焦 · 可以打字了'
  }
  else if (focusIndex.value === 1) {
    hitAllow.value = !hitAllow.value
    statusText.value = '已按下「允许」'
  }
  else {
    hitCancel.value = !hitCancel.value
    statusText.value = '已按下「取消」'
  }
}

function moveArrow(dir: 'up' | 'left' | 'right' | 'down') {
  if (dir === 'up' && !props.story)
    selectTarget(2)
  else if (dir === 'left' || (dir === 'down' && focusIndex.value === 2))
    selectTarget(0)
  else if (dir === 'right')
    selectTarget(1)
  else
    statusText.value = '已到达边界'
}

function jumpInput() {
  selectTarget(2)
  confirmFocus()
}

function exitFocus() {
  exited.value = true
  statusText.value = '监听已注销 · 0% 后台开销'
}

function reenterFocus() {
  exited.value = false
  selectTarget(0)
}

function onAimMove(event: PointerEvent) {
  if (!props.aiming)
    return
  const rect = (event.currentTarget as HTMLElement).getBoundingClientRect()
  aimX.value = Math.max(0, Math.min(92, ((event.clientX - rect.left) / rect.width) * 100))
  aimY.value = Math.max(0, Math.min(86, ((event.clientY - rect.top) / rect.height) * 100))
}

function onAimAllow() {
  hitAllow.value = true
  statusText.value = '已命中「允许」'
}

onMounted(() => {
  if (!props.aiming)
    updateRing()
})

watch(() => [props.aiming, props.story], () => {
  exited.value = false
  hitAllow.value = false
  hitCancel.value = false
  focusIndex.value = 0
  statusText.value = props.aiming ? '在画面上移动并点击「允许」' : '已选中「取消」'
  if (!props.aiming)
    updateRing()
})
</script>

<template>
  <TheaterStage
    :title="title"
    :copy="copy"
    :status="statusText"
    :transition-key="`focus-${props.story}-${props.aiming}`"
    :direction="props.direction"
  >
    <template #details-top>
      <slot name="details-top" />
    </template>

    <template #mac>
      <div class="yun-focus-area" @pointermove="onAimMove">
        <div ref="sheet" class="yun-sheet yun-focus-sheet">
          <b class="yun-focus-heading">允许访问文件夹？</b>
          <input
            v-if="!props.story"
            ref="inputEl"
            class="yun-focus-input"
            aria-label="文件夹名称"
            value="演示文稿"
            @focus="!props.aiming && !exited && selectTarget(2)"
          >
          <div class="yun-focus-actions">
            <button
              ref="cancelBtn"
              type="button"
              class="yun-focus-btn"
              :class="{ 'is-hit': hitCancel }"
              @click="!props.aiming && !exited && (selectTarget(0), confirmFocus())"
            >
              取消
            </button>
            <button
              ref="allowBtn"
              type="button"
              class="yun-focus-btn is-allow"
              :class="{ 'is-hit': hitAllow }"
              @click="props.aiming ? onAimAllow() : (!exited && (selectTarget(1), confirmFocus()))"
            >
              {{ hitAllow && props.aiming ? '已允许' : '允许' }}
            </button>
          </div>
          <i v-if="!props.aiming && !exited" class="yun-focus-ring" :style="ringStyle" aria-hidden="true" />
        </div>
        <svg
          v-if="props.aiming"
          class="yun-cursor"
          :style="{ left: `${aimX}%`, top: `${aimY}%` }"
          viewBox="0 0 22 28"
          aria-hidden="true"
        >
          <path fill="#091427" stroke="#fff" stroke-width="1.6" d="M2 2v21l6-6 4 9 5-2-4-9h8Z" />
        </svg>
      </div>
    </template>

    <template #phone>
      <template v-if="props.aiming">
        <span class="yun-aim-tip">指针模式<br>移动到电视上的<br>「允许」并点击</span>
      </template>
      <template v-else-if="exited">
        <img class="yun-logo" src="/wave.svg" alt="">
        <span class="yun-aim-tip">焦点已关闭</span>
      </template>
      <div v-else class="yun-dpad">
        <button type="button" class="yun-btn yun-dpad-btn yun-dpad-up" aria-label="向上移动焦点" @click="moveArrow('up')">↑</button>
        <button type="button" class="yun-btn yun-dpad-btn yun-dpad-left" aria-label="向左移动焦点" @click="moveArrow('left')">←</button>
        <button type="button" class="yun-btn yun-btn-primary yun-dpad-btn yun-dpad-ok" @click="confirmFocus">确认</button>
        <button type="button" class="yun-btn yun-dpad-btn" aria-label="向右移动焦点" @click="moveArrow('right')">→</button>
        <button type="button" class="yun-btn yun-dpad-btn yun-dpad-down" aria-label="向下移动焦点" @click="moveArrow('down')">↓</button>
      </div>
    </template>

    <template v-if="!props.aiming" #controls>
      <button v-if="exited" type="button" class="yun-btn yun-btn-primary" @click="reenterFocus">进入焦点</button>
      <template v-else>
        <button v-if="!props.story" type="button" class="yun-btn" @click="jumpInput">一键输入框</button>
        <button type="button" class="yun-btn" @click="exitFocus">退出焦点</button>
      </template>
    </template>
  </TheaterStage>
</template>

<style scoped>
.yun-focus-area {
  position: relative;
  width: 100%;
  height: 100%;
  display: grid;
  place-items: center;
}

.yun-focus-sheet {
  position: relative;
  width: 80%;
  padding: 11px 12px;
  gap: 7px;
}

.yun-focus-heading {
  font-size: 13px;
}

.yun-focus-input {
  width: 100%;
  border: 0;
  background: #dde9f7;
  border-radius: 7px;
  padding: 5px 8px;
  font: inherit;
  font-size: 12px;
  color: var(--yun-ink);
}

.yun-focus-actions {
  display: flex;
  gap: 10px;
  width: 100%;
}

.yun-focus-btn {
  flex: 1;
  min-width: 0;
  border: 0;
  border-radius: 7px;
  padding: 6px;
  background: #dde9f7;
  color: var(--yun-ink);
  font: inherit;
  font-size: 12px;
  font-weight: 600;
  cursor: pointer;
}

.yun-focus-btn.is-allow {
  background: var(--yun-blue);
  color: #fff;
}

.yun-focus-btn.is-hit {
  background: #057357;
  color: #fff;
}

.yun-focus-ring {
  position: absolute;
  outline: 3px solid #0076ff;
  outline-offset: 2px;
  box-shadow: 0 0 0 6px #fff, 0 0 14px #008cff99;
  border-radius: 9px;
  pointer-events: none;
  transition: left 0.22s ease, top 0.22s ease, width 0.22s ease, height 0.22s ease;
}

.yun-dpad {
  display: grid;
  grid-template-columns: repeat(3, 34px);
  gap: 4px;
}

.yun-dpad-btn {
  padding: 0;
  min-height: 33px;
  font-size: 14px;
}

.yun-dpad-up,
.yun-dpad-down {
  grid-column: 2;
}

.yun-dpad-left {
  grid-column: 1;
}

.yun-dpad-ok {
  font-size: 11px;
}

.yun-aim-tip {
  font-size: 12px;
  line-height: 1.5;
  color: var(--yun-muted);
}
</style>
