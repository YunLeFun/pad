<script setup lang="ts">
interface Props {
  title: string
  copy: string
  status: string
  linked?: boolean
  signal?: string
  menuLabel?: string
  streaming?: boolean
  transitionKey?: string
  direction?: 'next' | 'prev' | 'fade'
}

const props = withDefaults(defineProps<Props>(), {
  linked: true,
  signal: '本地直连',
  menuLabel: '云板',
  streaming: false,
  transitionKey: 'default',
  direction: 'fade',
})
</script>

<template>
  <div class="yun-exhibit">
    <div class="yun-theater" :class="{ 'is-linked': props.linked }">
      <div class="yun-monitor">
        <div class="yun-menubar">
          <img class="yun-logo yun-menubar-logo" src="/icon.svg" alt="">
          <span class="yun-menubar-host">Mac</span>
          <span class="yun-menu-slot">
            <slot name="menu">{{ props.menuLabel }}</slot>
          </span>
        </div>
        <div class="yun-desktop" :class="{ 'yun-streaming': props.streaming }">
          <Transition :name="props.direction === 'fade' ? 'yun-fade' : `yun-slide-${props.direction}`" mode="out-in">
            <div :key="props.transitionKey" class="yun-desktop-stage">
              <slot name="mac" />
            </div>
          </Transition>
        </div>
      </div>

      <svg class="yun-arc" viewBox="0 0 140 100" aria-hidden="true">
        <path d="M2 88Q132 92 132 2" />
        <path class="yun-arc-pulse" d="M2 88Q132 92 132 2" />
      </svg>

      <div class="yun-handset">
        <Transition :name="props.direction === 'fade' ? 'yun-fade' : `yun-slide-${props.direction}`" mode="out-in">
          <div :key="props.transitionKey" class="yun-handset-stage">
            <slot name="phone" />
          </div>
        </Transition>
      </div>

      <div class="yun-signal">{{ props.signal }}</div>
    </div>

    <div class="yun-details">
      <div v-if="$slots['details-top']" class="yun-details-top">
        <slot name="details-top" />
      </div>
      <Transition :name="props.direction === 'fade' ? 'yun-fade' : `yun-slide-${props.direction}`" mode="out-in">
        <div :key="props.transitionKey" class="yun-details-body">
          <h3 class="yun-details-title">{{ props.title }}</h3>
          <p class="yun-details-copy">{{ props.copy }}</p>
          <div v-if="$slots.controls" class="yun-controls">
            <slot name="controls" />
          </div>
        </div>
      </Transition>
      <div class="yun-feedback" aria-live="polite">
        <Transition name="yun-fade" mode="out-in">
          <span :key="props.status" class="yun-feedback-text">{{ props.status }}</span>
        </Transition>
      </div>
    </div>
  </div>
</template>

<style scoped>
.yun-exhibit {
  display: grid;
  grid-template-columns: 1.32fr 1fr;
  align-items: stretch;
  gap: clamp(20px, 3vw, 36px);
  width: 100%;
}

.yun-theater {
  position: relative;
  height: 436px;
  min-width: 0;
  border-radius: 24px;
  isolation: isolate;
  background: radial-gradient(ellipse at 75% 0, #b8edff, transparent 65%),
    linear-gradient(135deg, #e4f3ff, #c1d6ff 60%, #e6eeff);
  box-shadow: inset 0 1px 4px #245da514, inset 0 -1px #fff;
}

.yun-theater::before {
  content: '';
  position: absolute;
  inset: 0;
  z-index: -1;
  border-radius: inherit;
  background: repeating-radial-gradient(circle at 35% 70%, transparent 0 33px, #ffffff75 34px, transparent 35px);
  mask-image: radial-gradient(ellipse, #000, transparent 84%);
}

.yun-monitor,
.yun-handset {
  position: absolute;
  background: #eef6ff;
  border: 5px solid #121b2b;
  box-shadow: 0 0 0 1px #92a6bc, 0 0 0 2px #f8fcff, 0 14px 22px -6px #1733614a;
  text-align: center;
  font-size: 13px;
  font-weight: 550;
  color: var(--yun-ink);
}

.yun-monitor {
  width: 76%;
  right: 6%;
  top: 7%;
  height: 208px;
  border-radius: 13px;
  background: radial-gradient(ellipse at 85% 112%, #8776f8 0 19%, transparent 20%),
    radial-gradient(ellipse at 91% 124%, #4b82ed 0 45%, transparent 46%),
    radial-gradient(ellipse at -15% 0, #65caff 0 40%, transparent 41%),
    linear-gradient(150deg, #aedfff, #4886f3);
}

.yun-monitor::after {
  content: '';
  position: absolute;
  top: calc(100% + 5px);
  left: -6%;
  width: 112%;
  height: 8px;
  border-radius: 1px 1px 14px 14px;
  background: linear-gradient(#f9fdff, #8193a7);
  box-shadow: 0 5px 6px #26437240;
}

.yun-menubar {
  display: flex;
  height: 26px;
  padding: 0 10px;
  gap: 5px;
  align-items: center;
  background: #f8fcffbf;
  border-radius: 8px 8px 0 0;
  font-size: 11px;
  color: var(--yun-ink);
}

.yun-menubar-logo {
  width: 16px;
  height: 16px;
  filter: drop-shadow(0 1px 2px rgba(24, 94, 240, 0.18));
}

.yun-menubar-host {
  font-weight: 600;
}

.yun-menu-slot {
  margin-left: auto;
  display: flex;
  align-items: center;
  gap: 4px;
}

.yun-desktop {
  position: relative;
  height: calc(100% - 26px);
  overflow: hidden;
  border-radius: 0 0 8px 8px;
}

.yun-desktop-stage {
  position: relative;
  width: 100%;
  height: 100%;
  display: grid;
  place-items: center;
}

.yun-handset {
  bottom: 5%;
  left: 7%;
  height: 212px;
  width: 128px;
  border-radius: 25px;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  padding: 22px 6px 13px;
  background: linear-gradient(150deg, #fff, #e2ecff);
  overflow: hidden;
}

.yun-handset::before,
.yun-handset::after {
  content: '';
  position: absolute;
  top: 6px;
  width: 32%;
  height: 8px;
  border-radius: 10px;
  background: #0a1120;
}

.yun-handset::after {
  top: auto;
  bottom: 5px;
  height: 3px;
}

.yun-handset-stage {
  width: 100%;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 8px;
}

.yun-signal {
  position: absolute;
  bottom: 10%;
  right: 9%;
  font-size: 13px;
  color: #254372;
  font-weight: 600;
}

.yun-signal::before {
  content: '';
  display: inline-block;
  width: 7px;
  height: 7px;
  border-radius: 50%;
  background: #89a2c4;
  margin: 0 7px 1px 0;
  transition: background-color 0.28s ease, box-shadow 0.28s ease;
}

.yun-theater.is-linked .yun-signal::before {
  background: var(--yun-emerald);
  box-shadow: 0 0 0 4px #00af821c;
}

.yun-arc {
  position: absolute;
  bottom: 21%;
  left: 32%;
  width: 39%;
  height: 92px;
  z-index: -1;
  fill: none;
  stroke: #ffffffea;
  stroke-width: 3;
  overflow: visible;
  opacity: 0;
  pointer-events: none;
  transition: opacity 0.32s ease;
}

.yun-theater.is-linked .yun-arc {
  opacity: 1;
}

.yun-arc-pulse {
  stroke: #1676ff;
  stroke-dasharray: 12 240;
  stroke-linecap: round;
  animation: yun-travel 2s linear infinite;
}

.yun-details {
  height: 436px;
  display: flex;
  flex-direction: column;
  min-width: 0;
}

.yun-details-top {
  margin-bottom: 12px;
  flex-shrink: 0;
}

.yun-details-body {
  flex: 1;
  min-height: 0;
  display: flex;
  flex-direction: column;
  justify-content: center;
}

.yun-details-title {
  margin: 0;
  font-size: clamp(22px, 2.6vw, 27px);
  line-height: 1.26;
  font-weight: 750;
  letter-spacing: -0.025em;
  color: var(--yun-ink);
  text-wrap: balance;
}

.yun-details-copy {
  margin: 10px 0 14px;
  font-size: 14.5px;
  line-height: 1.68;
  color: var(--yun-muted);
}

.yun-controls {
  display: flex;
  flex-wrap: wrap;
  gap: 9px;
  align-items: center;
  position: relative;
}

.yun-feedback {
  margin-top: auto;
  border-top: 1px solid var(--yun-divider);
  padding-top: 12px;
  color: #104b9c;
  font-size: 13.5px;
  line-height: 1.55;
  min-height: 50px;
  flex-shrink: 0;
  display: flex;
  align-items: flex-start;
}

.yun-feedback::before {
  content: '';
  display: inline-block;
  width: 7px;
  height: 7px;
  border-radius: 50%;
  background: #1677fa;
  margin: 7px 8px 0 0;
  flex-shrink: 0;
}

.yun-feedback-text {
  display: inline-block;
}

@media (max-width: 760px) {
  .yun-exhibit {
    grid-template-columns: 1fr;
    gap: 14px;
  }

  .yun-theater {
    height: 356px;
    width: min(100%, 440px);
    margin: 0 auto;
  }

  .yun-monitor {
    height: 172px;
    top: 14px;
    right: 5%;
    width: 89%;
  }

  .yun-handset {
    height: 186px;
    bottom: 10px;
    left: 5%;
  }

  .yun-handset-stage {
    gap: 6px;
  }

  .yun-desktop {
    padding-left: 8%;
  }

  .yun-signal {
    right: 7%;
  }

  .yun-arc {
    left: 39%;
    width: 36%;
    bottom: 20%;
  }

  .yun-details {
    height: auto;
    min-height: 0;
  }

  .yun-details-body {
    justify-content: flex-start;
  }

  .yun-details-copy {
    margin: 6px 0 10px;
  }

  .yun-feedback {
    margin-top: 12px;
    padding-top: 10px;
    min-height: 44px;
  }
}

@media (prefers-reduced-transparency: reduce), (prefers-contrast: more) {
  .yun-theater {
    background: #d8eaff;
  }

  .yun-theater::before {
    display: none;
  }

  .yun-menubar {
    background: #fff;
  }
}
</style>
