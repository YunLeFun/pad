<script setup lang="ts">
import { computed, shallowRef } from 'vue'
import SegmentedTabs from './SegmentedTabs.vue'

interface ScreenPreset {
  id: 'phone' | 'outer' | 'inner' | 'menu'
  label: string
  src: string
  alt: string
}

const presets: ScreenPreset[] = [
  {
    id: 'phone',
    label: 'iPhone',
    src: '/yunpad.webp',
    alt: '云板 iPhone 主界面，顶部显示 Antigravity 图标与会话快捷条，底部按键带长按提示',
  },
  {
    id: 'outer',
    label: 'Duo 外屏',
    src: '/duo-outer.webp',
    alt: 'iPhone Duo 外屏的紧凑面板，显示 Antigravity 图标与会话快捷条',
  },
  {
    id: 'inner',
    label: 'Duo 内屏',
    src: '/duo-inner.webp',
    alt: 'iPhone Duo 展开后，左侧触控，右侧输入和快捷键',
  },
  {
    id: 'menu',
    label: '长按回车',
    src: '/return.webp',
    alt: '长按回车，组合键菜单对准回车键',
  },
]

const activeIndex = shallowRef(0)
const current = computed(() => presets[activeIndex.value] ?? presets[0])
const labels = presets.map(item => item.label)
</script>

<template>
  <div class="yun-device">
    <div class="yun-device-stage" :class="{ 'is-inner': current.id === 'inner' }">
      <div class="yun-phone" :data-screen="current.id">
        <span class="yun-side-key" aria-hidden="true" />
        <Transition name="yun-fade" mode="out-in">
          <img
            :key="current.id"
            class="yun-phone-img"
            :src="current.src"
            :alt="current.alt"
            :fetchpriority="current.id === 'phone' ? 'high' : undefined"
          >
        </Transition>
      </div>
    </div>

    <div class="yun-screen-switcher">
      <SegmentedTabs v-model="activeIndex" :labels="labels" label="切换云板界面预览" />
    </div>
  </div>
</template>

<style scoped>
.yun-device {
  width: 50%;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: clamp(16px, 3svh, 32px);
}

.yun-device-stage {
  width: 100%;
  height: min(68svh, 46vw, 760px);
  display: flex;
  align-items: center;
  justify-content: center;
  position: relative;
}

.yun-device-stage::before {
  content: '';
  position: absolute;
  width: 112%;
  aspect-ratio: 1;
  border-radius: 50%;
  background: repeating-radial-gradient(circle, transparent 0 calc(4vw - 2px), #ffffffcc calc(4vw - 1px), transparent 4vw),
    radial-gradient(circle, #88b8ff77, transparent 70%);
  mask-image: radial-gradient(circle, #000 35%, transparent 73%);
  pointer-events: none;
}

.yun-phone {
  height: 100%;
  aspect-ratio: 0.474;
  padding: 1.15%;
  position: relative;
  border-radius: 20% / 9.5%;
  background: linear-gradient(125deg, #47505e, #06070a 24%, #24272b 74%, #07090c) padding-box,
    linear-gradient(125deg, #b3bbc6, #555b66 23%, #d7ddea 48%, #696f78 78%, #b8c1cc) border-box;
  --rim: 3px;
  border: var(--rim) solid transparent;
  box-shadow: 0 3vw 4vw -2.3vw #27588699, 0 1.8vw 1.3vw -1.6vw #26496bba;
  transition: aspect-ratio 0.28s cubic-bezier(0.22, 1, 0.36, 1), height 0.28s cubic-bezier(0.22, 1, 0.36, 1);
}

.yun-side-key {
  position: absolute;
  pointer-events: none;
  left: calc(100% + var(--rim));
  top: 30%;
  height: 12%;
  width: clamp(2px, 1.15%, 4px);
  border-radius: 0 2px 2px 0;
  background: linear-gradient(#626975, #cbd1da 4%, #818894 12%, #6b7280 90%, #afb6c1 97%, #424957);
  box-shadow: inset 1px 0 #23283599, 1px 1px 2px #18253940;
}

.yun-phone[data-screen='inner'] .yun-side-key {
  height: 16%;
}

.yun-phone-img {
  display: block;
  width: 100%;
  height: 100%;
  object-fit: fill;
  border-radius: 16% / 7.4%;
}

.yun-phone[data-screen='outer'] {
  height: 87%;
  aspect-ratio: 0.7;
  border-radius: 14% / 10%;
}

.yun-phone[data-screen='outer'] .yun-phone-img {
  border-radius: 12% / 8.5%;
}

.yun-phone[data-screen='inner'] {
  height: auto;
  width: 96%;
  max-width: 86svh;
  aspect-ratio: 1.405;
  border-radius: 8% / 11%;
}

.yun-phone[data-screen='inner'] .yun-phone-img {
  border-radius: 6.8% / 9.5%;
}

.yun-phone:is([data-screen='phone'], [data-screen='menu'])::before,
.yun-phone:is([data-screen='phone'], [data-screen='menu'])::after {
  content: '';
  background: #050505;
  position: absolute;
  left: 50%;
  transform: translateX(-50%);
  border-radius: 50px;
}

.yun-phone:is([data-screen='phone'], [data-screen='menu'])::before {
  top: 2.5%;
  width: 30%;
  height: 4%;
}

.yun-phone:is([data-screen='phone'], [data-screen='menu'])::after {
  bottom: 2.3%;
  width: 36%;
  height: 0.7%;
}

.yun-screen-switcher {
  position: relative;
  width: min(100%, 420px);
  padding: 2px;
  border-radius: 100px;
  background: var(--yun-glass);
  border: 1px solid #ffffffc9;
  box-shadow: var(--yun-edge);
  backdrop-filter: blur(22px) saturate(160%);
  -webkit-backdrop-filter: blur(22px) saturate(160%);
}

.yun-screen-switcher :deep(.yun-segments) {
  background: transparent;
  box-shadow: none;
}

@media (max-width: 960px), (max-aspect-ratio: 1/1) {
  .yun-device {
    width: 100%;
    gap: 20px;
  }

  .yun-screen-switcher {
    order: -1;
    width: min(100%, 380px);
  }

  .yun-device-stage {
    height: min(104vw, 560px);
  }

  .yun-device-stage.is-inner {
    height: min(70vw, 480px);
  }

  .yun-device-stage::before {
    width: 109%;
    background: repeating-radial-gradient(circle, transparent 0 calc(10vw - 2px), #fff9 10vw);
  }

  .yun-phone[data-screen='inner'] {
    width: 100%;
    max-width: 720px;
  }
}
</style>
