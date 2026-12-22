<script setup lang="ts">
import { shallowRef } from 'vue'
import TheaterStage from '../TheaterStage.vue'

interface Props {
  direction?: 'next' | 'prev' | 'fade'
}

const props = withDefaults(defineProps<Props>(), {
  direction: 'fade',
})

const right = shallowRef(false)

function toggleMove() {
  right.value = !right.value
}
</script>

<template>
  <TheaterStage
    title="从沙发上操作 Mac"
    copy="Mac 接上电视，看得清画面，却得起身找键盘。于是我们让电视继续显示画面，手机只传操作。"
    :status="right ? '电视指针已右移 · 手机 0% 视频解码' : 'iPhone · 0% 视频解码'"
    transition-key="sofa"
    :direction="props.direction"
  >
    <template #menu>
      <span class="yun-display-flow">
        <span>Mac</span>
        <i class="yun-display-line" />
        <span>电视</span>
      </span>
    </template>

    <template #mac>
      <div class="yun-landscape">
        <b>HDMI / AirPlay</b>
        <svg
          class="yun-cursor yun-sofa-cursor"
          :style="{ left: right ? '76%' : '22%', top: right ? '34%' : '62%' }"
          viewBox="0 0 22 28"
          aria-hidden="true"
        >
          <path fill="#091427" stroke="#fff" stroke-width="1.6" d="M2 2v21l6-6 4 9 5-2-4-9h8Z" />
        </svg>
      </div>
    </template>

    <template #phone>
      <img class="yun-logo" src="/wave.svg" alt="">
      <span class="yun-sofa-note">仅传控制指令</span>
      <button type="button" class="yun-btn yun-btn-sm" @click="toggleMove">移动指针</button>
    </template>
  </TheaterStage>
</template>

<style scoped>
.yun-display-flow {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 11px;
  font-weight: 600;
}

.yun-display-line {
  width: 44px;
  height: 3px;
  position: relative;
  background: #d5e6fb;
  border-radius: 99px;
}

.yun-display-line::before {
  content: '';
  position: absolute;
  left: 0;
  top: -2px;
  width: 7px;
  height: 7px;
  border-radius: 50%;
  background: var(--yun-blue);
  animation: yun-packet 1.6s linear infinite;
}

.yun-sofa-cursor {
  transition: left 0.45s cubic-bezier(0.22, 1, 0.36, 1), top 0.45s cubic-bezier(0.22, 1, 0.36, 1);
}

.yun-sofa-note {
  font-size: 12px;
  color: var(--yun-muted);
}
</style>
