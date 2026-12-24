<script setup lang="ts">
import { computed, shallowRef } from 'vue'
import TheaterStage from '../TheaterStage.vue'

interface Props {
  direction?: 'next' | 'prev' | 'fade'
}

const props = withDefaults(defineProps<Props>(), {
  direction: 'fade',
})

const stepIndex = shallowRef(0)

const steps = [
  '授予辅助功能',
  'LAN / AWDL 自动发现',
  '核对 6 位设备码',
]

const signalText = computed(() => ['待授权', '附近设备', '等待确认', '本地直连'][stepIndex.value])
const statusText = computed(() => [
  '在模拟 Mac 上授予权限，让云板可以操作键盘和鼠标。',
  '允许本地网络访问，同一 Wi-Fi 或点对点开启后选择附近的 Mac。',
  '对照两端号码，仅在一致时允许连接。',
  '已连接 · 下次可自动重连，随时可在 Mac 菜单栏撤销信任。',
][stepIndex.value])
</script>

<template>
  <TheaterStage
    title="让两台设备相认"
    copy="先在 Mac 菜单栏打开云板，再跟着演示试一次配对。"
    :status="statusText"
    :signal="signalText"
    :linked="stepIndex === 3"
    transition-key="pairing"
    :direction="props.direction"
  >
    <template #mac>
      <div class="yun-sheet">
        <template v-if="stepIndex === 0">
          <span>允许云板控制这台 Mac？</span>
          <button type="button" class="yun-btn yun-btn-primary yun-btn-sm" @click="stepIndex = 1">授予辅助功能</button>
        </template>
        <template v-else-if="stepIndex === 1">
          <img class="yun-logo" src="/icon.svg" alt="">
          <span>等待 iPhone 选择这台 Mac</span>
        </template>
        <template v-else-if="stepIndex === 2">
          <span>信任这台 iPhone？</span>
          <b class="yun-digits">628 415</b>
          <button type="button" class="yun-btn yun-btn-primary yun-btn-sm" @click="stepIndex = 3">允许并记住</button>
        </template>
        <template v-else>
          <img class="yun-logo" src="/icon.svg" alt="">
          <b>已信任 iPhone</b>
        </template>
      </div>
    </template>

    <template #phone>
      <img class="yun-logo" src="/icon.svg" alt="">
      <template v-if="stepIndex === 0">
        <span>云板</span>
        <small class="yun-pair-sub">等待 Mac</small>
      </template>
      <template v-else-if="stepIndex === 1">
        <span>附近的电脑</span>
        <button type="button" class="yun-btn yun-btn-sm" @click="stepIndex = 2">我的 Mac ›</button>
      </template>
      <template v-else-if="stepIndex === 2">
        <span>设备码</span>
        <b class="yun-digits">628 415</b>
      </template>
      <template v-else>
        <b>已连接</b>
        <small class="yun-pair-sub">我的 Mac</small>
      </template>
    </template>

    <template #controls>
      <ol class="yun-steps">
        <li
          v-for="(label, index) in steps"
          :key="label"
          class="yun-step"
          :class="{ 'is-done': index < stepIndex, 'is-current': index === stepIndex }"
        >
          <span class="yun-step-dot">{{ index < stepIndex ? '✓' : index + 1 }}</span>
          <span>{{ label }}</span>
        </li>
      </ol>
      <button type="button" class="yun-btn" @click="stepIndex = 0">↻ 重新配对</button>
    </template>
  </TheaterStage>
</template>

<style scoped>
.yun-pair-sub {
  font-size: 12px;
  color: var(--yun-subtle);
}

.yun-steps {
  list-style: none;
  padding: 0;
  margin: 0 0 6px;
  width: 100%;
}

.yun-step {
  display: flex;
  align-items: center;
  gap: 10px;
  font-size: 13.5px;
  color: #48617d;
  padding: 5px 0;
}

.yun-step-dot {
  display: grid;
  place-items: center;
  width: 24px;
  height: 24px;
  border-radius: 50%;
  background: #e2eefb;
  color: #124fae;
  font-size: 12px;
  font-weight: 700;
  flex-shrink: 0;
  transition: background-color 0.25s ease, color 0.25s ease, box-shadow 0.25s ease;
}

.yun-step.is-current {
  color: var(--yun-blue);
  font-weight: 650;
}

.yun-step.is-current .yun-step-dot {
  background: var(--yun-blue);
  color: #fff;
  box-shadow: 0 0 0 4px #d2e8ff;
}

.yun-step.is-done .yun-step-dot {
  background: #c4f2e2;
  color: #007451;
}
</style>
