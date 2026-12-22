<script setup lang="ts">
import { computed, shallowRef } from 'vue'
import TheaterStage from '../TheaterStage.vue'

interface Props {
  story?: boolean
  direction?: 'next' | 'prev' | 'fade'
}

const props = withDefaults(defineProps<Props>(), {
  story: false,
  direction: 'fade',
})

const active = shallowRef(false)
const endedOnce = shallowRef(false)
const frozen = shallowRef(false)
const tapX = shallowRef(58)
const tapY = shallowRef(48)
const mirrorX = shallowRef(58)
const mirrorY = shallowRef(48)
const statusText = shallowRef('关闭 · 零采集 / 零编码 / 零监听')

const lifecycleSteps = [
  '待机 0%',
  '单窗口采集 · 硬件 H.264 / AES-256-GCM',
  '退出即销毁端口与内存',
]

const currentStep = computed(() => (active.value ? 1 : endedOnce.value ? 2 : 0))
const title = computed(() => (props.story ? '按需看屏，关闭零开销' : '把一个窗口带走'))
const copy = computed(() =>
  `${props.story
    ? '离桌时，只想看一眼进度。打开看屏才建立独立视频通道，退出就释放资源。'
    : '先在 Mac 授予屏幕录制权限。开启后点手机里的画面，或截屏定格、点选标注位置。'} V1 密钥经明文控制通道交换，请仅在可信网络使用。`,
)

function setViewing(on: boolean) {
  if (active.value && !on)
    endedOnce.value = true
  active.value = on
  frozen.value = false
  tapX.value = 58
  tapY.value = 48
  mirrorX.value = 58
  mirrorY.value = 48
  statusText.value = on ? '单窗口 · AES-256-GCM · H.264' : '关闭 · 零采集 / 零编码 / 零监听'
}

function toggleFreeze() {
  frozen.value = !frozen.value
  if (!frozen.value) {
    mirrorX.value = tapX.value
    mirrorY.value = tapY.value
  }
  statusText.value = frozen.value ? '已暂停看屏 · 轻点定格画面标注' : '单窗口 · AES-256-GCM · H.264'
}

function onMirrorClick(event: MouseEvent) {
  const rect = (event.currentTarget as HTMLElement).getBoundingClientRect()
  const x = event.detail ? ((event.clientX - rect.left) / rect.width) * 100 : 50
  const y = event.detail ? ((event.clientY - rect.top) / rect.height) * 100 : 50
  mirrorX.value = Math.max(8, Math.min(92, x))
  mirrorY.value = Math.max(12, Math.min(88, y))
  if (!frozen.value) {
    tapX.value = mirrorX.value
    tapY.value = mirrorY.value
  }
  statusText.value = frozen.value ? '已标注 · 原窗口未改变' : '已点按 Mac 窗口 · AES-256-GCM · H.264'
}
</script>

<template>
  <TheaterStage
    :title="title"
    :copy="copy"
    :status="statusText"
    :linked="active"
    :signal="active ? '独立视频通道' : '视频通道关闭'"
    :streaming="active"
    :transition-key="`liveview-${props.story}`"
    :direction="props.direction"
  >
    <template #menu>
      <template v-if="active">
        <svg width="18" height="15" viewBox="0 0 24 20" aria-label="看屏中">
          <path d="M1 10Q12 -6 23 10Q12 26 1 10Z" fill="none" stroke="currentColor" stroke-width="2" />
          <circle cx="12" cy="10" r="4" fill="currentColor" />
        </svg>
        <button type="button" class="yun-btn yun-btn-sm yun-stop-btn" @click="setViewing(false)">一键停止</button>
      </template>
      <span v-else>云板</span>
    </template>

    <template #mac>
      <div class="yun-landscape">
        <b>湖畔日落</b>
        <i
          v-show="active"
          class="yun-tap-dot"
          :style="{ left: `${tapX}%`, top: `${tapY}%` }"
          aria-hidden="true"
        />
      </div>
    </template>

    <template #phone>
      <template v-if="active">
        <span class="yun-mirror-label">随身看屏</span>
        <button
          type="button"
          class="yun-mirror"
          :class="{ 'is-frozen': frozen }"
          aria-label="点控镜像窗口"
          @click="onMirrorClick"
        >
          <div class="yun-landscape yun-mirror-scene">
            <b>湖畔日落</b>
            <i
              class="yun-tap-dot"
              :style="{ left: `${mirrorX}%`, top: `${mirrorY}%` }"
              aria-hidden="true"
            />
          </div>
        </button>
      </template>
      <template v-else>
        <img class="yun-logo" src="/wave.svg" alt="">
        <span class="yun-mirror-label">看屏已关闭</span>
      </template>
    </template>

    <template #controls>
      <button type="button" class="yun-btn yun-btn-primary" :aria-pressed="active" @click="setViewing(!active)">
        {{ active ? '关闭看屏' : '开启看屏' }}
      </button>
      <button v-if="!props.story" type="button" class="yun-btn" :disabled="!active" @click="toggleFreeze">
        {{ frozen ? '恢复看屏' : '截屏标注' }}
      </button>
      <ol v-else class="yun-lifecycle">
        <li
          v-for="(label, idx) in lifecycleSteps"
          :key="label"
          class="yun-lifecycle-item"
          :class="{ 'is-current': idx === currentStep }"
        >
          <span class="yun-lifecycle-dot">{{ idx + 1 }}</span>
          <span>{{ label }}</span>
        </li>
      </ol>
    </template>
  </TheaterStage>
</template>

<style scoped>
.yun-stop-btn {
  min-height: 22px;
  padding: 2px 7px;
  font-size: 11px;
}

.yun-mirror-label {
  font-size: 12px;
  font-weight: 600;
}

.yun-mirror {
  width: 100%;
  height: 80px;
  padding: 0;
  border: 0;
  background: none;
  border-radius: 9px;
  position: relative;
  cursor: pointer;
  overflow: hidden;
}

.yun-mirror-scene {
  width: 100%;
  height: 100%;
}

.yun-mirror-scene b {
  font-size: 10px;
}

.yun-mirror.is-frozen::after {
  content: '';
  position: absolute;
  inset: 14%;
  border: 2px dashed #fff;
  box-shadow: 0 0 0 10px #08142a50;
  pointer-events: none;
}

.yun-tap-dot {
  position: absolute;
  width: 13px;
  height: 13px;
  background: #fff;
  box-shadow: 0 0 0 4px #0053dc;
  border-radius: 50%;
  transform: translate(-50%, -50%);
  animation: yun-ripple 1.6s infinite;
  transition: left 0.25s ease, top 0.25s ease;
}

.yun-mirror.is-frozen .yun-tap-dot {
  background: #fa4527;
  box-shadow: 0 0 0 2px #fff;
  animation: none;
}

.yun-lifecycle {
  list-style: none;
  padding: 0;
  margin: 4px 0 0;
  width: 100%;
}

.yun-lifecycle-item {
  display: flex;
  align-items: center;
  gap: 8px;
  font-size: 13px;
  color: #48617d;
  padding: 4px 0;
}

.yun-lifecycle-dot {
  display: grid;
  place-items: center;
  width: 22px;
  height: 22px;
  border-radius: 50%;
  background: #e2eefb;
  color: #124fae;
  font-size: 11px;
  font-weight: 700;
  flex-shrink: 0;
}

.yun-lifecycle-item.is-current {
  color: var(--yun-blue);
  font-weight: 650;
}

.yun-lifecycle-item.is-current .yun-lifecycle-dot {
  background: var(--yun-blue);
  color: #fff;
  box-shadow: 0 0 0 4px #d2e8ff;
}
</style>
