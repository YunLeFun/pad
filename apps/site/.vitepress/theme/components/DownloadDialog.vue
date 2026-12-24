<script setup lang="ts">
import { nextTick, onUnmounted, shallowRef, useTemplateRef } from 'vue'
import { usePadReleases } from '../composables/usePadReleases'
import { useReducedMotion } from '../composables/useReducedMotion'

const releases = usePadReleases()

const dialogRef = useTemplateRef<HTMLDialogElement>('dialog')
const closeRef = useTemplateRef<HTMLButtonElement>('closeBtn')
const reduced = useReducedMotion()
const isClosing = shallowRef(false)

async function show(byKeyboard = false) {
  isClosing.value = false
  await nextTick()
  const el = dialogRef.value
  if (!el)
    return
  if (!el.open)
    el.showModal()
  el.scrollTop = 0
  if (byKeyboard)
    closeRef.value?.focus({ preventScroll: true })
  else
    el.focus({ preventScroll: true })
}

function dismiss() {
  const el = dialogRef.value
  if (!el || !el.open || isClosing.value)
    return
  if (reduced.value) {
    el.close()
    return
  }
  isClosing.value = true
  Promise.allSettled(el.getAnimations().map(anim => anim.finished)).then(() => {
    if (isClosing.value && el.open) {
      el.close()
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
    id="download"
    ref="dialog"
    class="yun-dl-dialog"
    :class="{ 'is-closing': isClosing }"
    tabindex="-1"
    aria-labelledby="download-title"
    @cancel="onCancel"
    @click="onBackdropClick"
    @close="onNativeClose"
  >
    <div class="yun-dl-bar">
      <h2 id="download-title" class="yun-dl-title">获取体验版</h2>
      <button ref="closeBtn" type="button" class="yun-dl-close" aria-label="关闭" @click="dismiss">×</button>
    </div>

    <div class="yun-dl-body">
      <div class="yun-direct" aria-label="iPhone 与 Mac 本地直连">
        <div class="yun-direct-phone"><img class="yun-logo" src="/icon.svg" alt=""></div>
        <svg class="yun-direct-arc" viewBox="0 0 180 80" aria-hidden="true">
          <path d="M2 68Q90 -42 178 68" />
          <path class="yun-direct-pulse" d="M2 68Q90 -42 178 68" />
        </svg>
        <b class="yun-direct-label">本地直连</b>
        <div class="yun-direct-mac"><img class="yun-logo" src="/icon.svg" alt=""></div>
      </div>

      <div class="yun-dl-grid">
        <div class="yun-dl-card">
          <b class="yun-dl-card-title">iPhone / iPad</b>
          <small class="yun-dl-card-sub">iOS 17.0 及以上</small>
          <a
            class="yun-btn yun-btn-primary yun-dl-action"
            :href="releases.iosTestFlightUrl"
            target="_blank"
            rel="noopener noreferrer"
          >
            通过 TestFlight 加入
          </a>
        </div>
        <div class="yun-dl-card">
          <b class="yun-dl-card-title">Mac 菜单栏伴侣端</b>
          <small class="yun-dl-card-sub">{{ releases.macos.minimumVersion || 'macOS 14.0 及以上 · Apple 已公证' }}</small>
          <a
            class="yun-btn yun-btn-primary yun-dl-action"
            :href="releases.macos.assets[0]?.url"
          >
            下载 v{{ releases.macos.version }} DMG
          </a>
        </div>
        <div v-if="releases.windows" class="yun-dl-card">
          <b class="yun-dl-card-title">Windows 宿主端</b>
          <small class="yun-dl-card-sub">{{ releases.windows.minimumVersion || 'Windows 10/11' }} · v{{ releases.windows.version }}</small>
          <a
            v-for="(asset, idx) in releases.windows.assets"
            :key="asset.id"
            class="yun-btn yun-dl-action"
            :class="idx === 0 ? 'yun-btn-primary' : ''"
            :href="asset.url"
          >
            {{ asset.label }}
          </a>
        </div>
        <div v-if="releases.android" class="yun-dl-card">
          <b class="yun-dl-card-title">Android 客户端</b>
          <small class="yun-dl-card-sub">{{ releases.android.minimumVersion || 'Android 9.0+' }} · v{{ releases.android.version }}</small>
          <a
            v-for="(asset, idx) in releases.android.assets"
            :key="asset.id"
            class="yun-btn yun-dl-action"
            :class="idx === 0 ? 'yun-btn-primary' : ''"
            :href="asset.url"
          >
            {{ asset.label }}
          </a>
        </div>
      </div>

      <ol class="yun-ready">
        <li class="yun-ready-step"><span>1</span>安装两端</li>
        <li class="yun-ready-step"><span>2</span>授权辅助功能</li>
        <li class="yun-ready-step"><span>3</span>核对设备码</li>
      </ol>

      <p class="yun-dl-note">
        无需账号，无云端中转。V1 控制通道为明文，请仅在可信局域网或 Apple 点对点连接中使用。
      </p>

      <div class="yun-dl-links">
        <a href="https://github.com/YunLeFun/pad" target="_blank" rel="noopener noreferrer">GitHub 源码 ↗</a>
        <a href="/privacy">隐私政策</a>
        <a href="/download/">详细安装说明 →</a>
      </div>
    </div>
  </dialog>
</template>

<style scoped>
.yun-dl-dialog {
  width: min(700px, 92vw);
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
  --space: clamp(16px, 3vw, 30px);
}

.yun-dl-dialog:focus {
  outline: none;
}

.yun-dl-dialog[open] {
  animation: yun-arrive 0.28s ease-out;
}

.yun-dl-dialog::backdrop {
  background: #18366455;
  backdrop-filter: blur(10px);
  animation: yun-fade 0.25s;
}

.yun-dl-dialog.is-closing {
  animation: yun-arrive 0.18s reverse both;
  pointer-events: none;
}

.yun-dl-dialog.is-closing::backdrop {
  animation: yun-fade 0.18s reverse both;
}

.yun-dl-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 18px var(--space);
}

.yun-dl-title {
  margin: 0;
  font-size: 24px;
  font-weight: 750;
  letter-spacing: -0.03em;
}

.yun-dl-close {
  width: 38px;
  height: 38px;
  padding: 0;
  border: 0;
  border-radius: 50%;
  background: #e4edf8;
  color: var(--yun-ink);
  font-size: 24px;
  line-height: 1;
  cursor: pointer;
}

.yun-dl-close:hover {
  background: #d7e6f9;
  color: var(--yun-blue);
}

.yun-dl-close:focus-visible {
  outline: 3px solid var(--yun-blue);
  outline-offset: 2px;
}

.yun-dl-body {
  padding: 0 var(--space) var(--space);
}

.yun-direct {
  position: relative;
  height: 158px;
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 14px;
  border-radius: 24px;
  isolation: isolate;
  background: radial-gradient(ellipse at 75% 0, #b8edff, transparent 65%),
    linear-gradient(135deg, #e4f3ff, #c1d6ff 60%, #e6eeff);
  box-shadow: inset 0 1px 4px #245da514, inset 0 -1px #fff;
}

.yun-direct-phone,
.yun-direct-mac {
  display: grid;
  place-items: center;
  background: #eef6ff;
  border: 4px solid #121b2b;
  box-shadow: 0 0 0 1px #92a6bc, 0 0 0 2px #f8fcff, 0 14px 22px -6px #1733614a;
}

.yun-direct-phone {
  width: 61px;
  height: 114px;
  border-radius: 15px;
}

.yun-direct-phone .yun-logo {
  width: 26px;
  height: 26px;
}

.yun-direct-mac {
  width: 150px;
  height: 94px;
  border-radius: 12px;
}

.yun-direct-arc {
  width: 28%;
  fill: none;
  stroke: #ffffffea;
  stroke-width: 3;
  overflow: visible;
}

.yun-direct-pulse {
  stroke: #1676ff;
  stroke-dasharray: 12 240;
  stroke-linecap: round;
  animation: yun-travel 2s linear infinite;
}

.yun-direct-label {
  position: absolute;
  left: 44%;
  transform: translateX(-50%);
  margin-top: 24px;
  font-size: 13px;
  color: #13478b;
}

.yun-dl-grid {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(220px, 1fr));
  gap: 12px;
  margin: 16px 0;
}

.yun-dl-card {
  background: #fff;
  border-radius: 20px;
  box-shadow: var(--yun-edge);
  padding: 18px;
  display: grid;
  gap: 6px;
}

.yun-dl-card-title {
  font-size: 16px;
}

.yun-dl-card-sub {
  color: #455976;
  font-size: 13px;
}

.yun-dl-action {
  margin-top: 8px;
  text-decoration: none;
}

.yun-ready {
  list-style: none;
  padding: 0 0 14px;
  margin: 0;
  display: flex;
  justify-content: space-around;
  border-bottom: 1px solid #d1e1f2;
}

.yun-ready-step {
  display: flex;
  align-items: center;
  gap: 8px;
  font-size: 13.5px;
  color: #48617d;
}

.yun-ready-step span {
  display: grid;
  place-items: center;
  width: 24px;
  height: 24px;
  border-radius: 50%;
  background: #e2eefb;
  color: #124fae;
  font-weight: 700;
  font-size: 12px;
}

.yun-dl-note {
  margin: 14px 0 10px;
  font-size: 13.5px;
  line-height: 1.65;
  color: var(--yun-muted);
}

.yun-dl-links {
  display: flex;
  flex-wrap: wrap;
  gap: 16px;
}

.yun-dl-links a {
  color: var(--yun-blue);
  text-decoration: none;
  font-size: 13.5px;
  font-weight: 600;
}

.yun-dl-links a:hover {
  text-decoration: underline;
}

@media (max-width: 560px) {
  .yun-dl-grid {
    grid-template-columns: 1fr;
  }

  .yun-direct {
    height: 136px;
    gap: 8px;
  }

  .yun-direct-mac {
    width: 112px;
    height: 76px;
  }

  .yun-direct-label {
    font-size: 12px;
    left: 45%;
  }

  .yun-ready-step {
    font-size: 12px;
    gap: 4px;
  }
}
</style>
