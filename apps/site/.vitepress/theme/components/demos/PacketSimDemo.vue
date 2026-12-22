<script setup lang="ts">
import { shallowRef } from 'vue'
import TheaterStage from '../TheaterStage.vue'
import { useScheduler } from '../../composables/useScheduler'

interface Props {
  direction?: 'next' | 'prev' | 'fade'
}

const props = withDefaults(defineProps<Props>(), {
  direction: 'fade',
})

const fallback = shallowRef(false)
const lost = shallowRef(false)
const distance = shallowRef('0 px')
const statusText = shallowRef('两条通道同时工作')

const { later, stop } = useScheduler()

function simulateLoss() {
  stop()
  lost.value = false
  distance.value = '10 px'
  statusText.value = '收到第一包 · 累计 10 px'
  later(() => {
    lost.value = true
    statusText.value = '20 px 包丢失 · 指针停在 10 px，点击仍送达'
  }, 650)
  later(() => {
    lost.value = false
    distance.value = '30 px'
    statusText.value = '收到累计 30 px · 补走 20 px，位移已追平'
  }, 1800)
}

function toggleFallback() {
  stop()
  lost.value = false
  fallback.value = !fallback.value
  distance.value = '0 px'
  statusText.value = fallback.value ? 'UDP 不可用 · 所有操作经 TCP 传输' : '双通道已恢复'
}
</script>

<template>
  <TheaterStage
    title="把滑动和点击分开"
    copy="滑动发的是累计位移。丢掉中间一包，下一包就能补齐距离。点击和按键则要可靠地逐个送达。"
    :status="statusText"
    transition-key="packets"
    :direction="props.direction"
  >
    <template #mac>
      <div class="yun-sheet yun-lanes" :class="{ 'is-lost': lost, 'is-fallback': fallback }">
        <b class="yun-lane-title">{{ fallback ? 'UDP · 已停用' : 'UDP · 累计位移' }}</b>
        <i class="yun-lane yun-lane-udp" />
        <b class="yun-lane-title">{{ fallback ? 'TCP · 位移、点击与按键' : 'TCP · 点击与按键' }}</b>
        <i class="yun-lane yun-lane-tcp" />
      </div>
    </template>

    <template #phone>
      <span class="yun-pkt-label">Mac 已收到</span>
      <b class="yun-pkt-distance">{{ distance }}</b>
      <span class="yun-pkt-ok">点击 ✓</span>
    </template>

    <template #controls>
      <button type="button" class="yun-btn yun-btn-primary" :disabled="fallback" @click="simulateLoss">模拟丢包</button>
      <button type="button" class="yun-btn" :aria-pressed="fallback" @click="toggleFallback">仅 TCP 回退</button>
    </template>
  </TheaterStage>
</template>

<style scoped>
.yun-lanes {
  width: 82%;
  padding: 15px;
  gap: 5px;
  justify-items: stretch;
  text-align: center;
}

.yun-lane-title {
  font-size: 12px;
}

.yun-lane {
  display: block;
  height: 6px;
  background: #d8eaff;
  border-radius: 5px;
  width: 100%;
  position: relative;
  margin: 4px 0 8px;
}

.yun-lane::before {
  content: '';
  position: absolute;
  left: 0;
  top: -3px;
  width: 12px;
  height: 12px;
  border-radius: 50%;
  background: #0965ee;
  animation: yun-packet 1.4s infinite linear;
}

.yun-lane-tcp::before {
  background: #008466;
  animation-duration: 2s;
}

.yun-lanes.is-lost .yun-lane-udp::before {
  content: '×';
  color: #ba3022;
  background: #fff;
  animation: none;
  left: 50%;
  transform: translateX(-50%);
  line-height: 12px;
  font-size: 12px;
  font-style: normal;
}

.yun-lanes.is-fallback .yun-lane-udp::before {
  display: none;
}

.yun-pkt-label {
  font-size: 12px;
  color: var(--yun-muted);
}

.yun-pkt-distance {
  font-size: 20px;
  color: var(--yun-blue);
  font-family: var(--yun-mono);
}

.yun-pkt-ok {
  font-size: 12px;
  color: var(--yun-emerald);
  font-weight: 600;
}
</style>
