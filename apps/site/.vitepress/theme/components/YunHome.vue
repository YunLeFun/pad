<script setup lang="ts">
import { useTemplateRef } from 'vue'
import DevicePreview from './DevicePreview.vue'
import ShowcaseDialog from './ShowcaseDialog.vue'
import DownloadDialog from './DownloadDialog.vue'

const guideDialog = useTemplateRef<InstanceType<typeof ShowcaseDialog>>('guideDialog')
const notesDialog = useTemplateRef<InstanceType<typeof ShowcaseDialog>>('notesDialog')
const demoDialog = useTemplateRef<InstanceType<typeof ShowcaseDialog>>('demoDialog')
const downloadDialog = useTemplateRef<InstanceType<typeof DownloadDialog>>('downloadDialog')

const byKeyboard = (event: MouseEvent) => event.detail === 0
</script>

<template>
  <div class="yun-home">
    <header class="yun-header">
      <a class="yun-brand" href="/">
        <img class="yun-brand-icon" src="/wave.svg" alt="">
        <span>云板</span>
      </a>
      <nav class="yun-nav" aria-label="主导航">
        <button type="button" class="yun-nav-btn" @click="guideDialog?.show(byKeyboard($event))">使用指南</button>
        <button type="button" class="yun-nav-btn" @click="notesDialog?.show(byKeyboard($event))">研发手记</button>
        <a class="yun-nav-link" href="/guide/">文档</a>
        <button type="button" class="yun-nav-btn" @click="downloadDialog?.show(byKeyboard($event))">获取体验版</button>
      </nav>
    </header>

    <main class="yun-hero">
      <section class="yun-hero-copy">
        <h1 class="yun-hero-title">
          用 iPhone<br>
          <span class="yun-hero-accent">掌控 Mac。</span>
        </h1>
        <p class="yun-hero-desc">
          滑动、听写、切换会话。<br>
          让手机变成随手可用的无线触控板。
        </p>
        <div class="yun-hero-actions">
          <button type="button" class="yun-play" @click="demoDialog?.show(byKeyboard($event))">
            <svg width="1em" height="1em" viewBox="0 0 20 20" aria-hidden="true">
              <path fill="currentColor" d="M3 3Q3 0 6 2L18 9Q20 10 18 11L6 18Q3 20 3 17Z" />
            </svg>
            手势演示
          </button>
        </div>
      </section>

      <DevicePreview />
    </main>

    <ShowcaseDialog ref="guideDialog" kind="guide" title="使用指南" doc-link="/guide/" doc-label="阅读完整指南" />
    <ShowcaseDialog ref="notesDialog" kind="notes" title="研发手记" doc-link="/notes/" doc-label="阅读全部手记" />
    <ShowcaseDialog ref="demoDialog" kind="demo" title="手势演示" doc-link="/architecture/" doc-label="查看通信架构" />
    <DownloadDialog ref="downloadDialog" />
  </div>
</template>

<style scoped>
.yun-home {
  min-height: 100svh;
  overflow-x: clip;
}

.yun-header {
  width: min(91%, 1480px);
  margin: auto;
  height: clamp(74px, 11svh, 112px);
  display: flex;
  align-items: center;
  justify-content: space-between;
  position: relative;
  z-index: 2;
}

.yun-brand {
  display: inline-flex;
  align-items: center;
  gap: 0.46em;
  font-size: clamp(23px, 2.1vw, 34px);
  font-weight: 760;
  letter-spacing: -0.04em;
  color: var(--yun-ink);
  text-decoration: none;
}

.yun-brand-icon {
  width: 1.5em;
  border-radius: 28%;
  background: linear-gradient(145deg, #249fff, #034dff);
  box-shadow: inset 0 1px 2px #fff9, 0 6px 16px #0876fa27;
}

.yun-nav {
  display: flex;
  align-items: center;
  padding: 5px;
  gap: 3px;
  border-radius: 100px;
  background: var(--yun-glass);
  border: 1px solid #ffffffc9;
  box-shadow: var(--yun-edge);
  backdrop-filter: blur(24px) saturate(160%);
  -webkit-backdrop-filter: blur(24px) saturate(160%);
}

.yun-nav-btn,
.yun-nav-link {
  display: inline-flex;
  align-items: center;
  border-radius: 100px;
  padding: 0 1.15em;
  min-height: 42px;
  border: 0;
  background: none;
  color: var(--yun-ink);
  font: inherit;
  font-weight: 600;
  text-decoration: none;
  white-space: nowrap;
  cursor: pointer;
  transition: background-color 0.16s ease, color 0.16s ease, transform 0.16s ease;
}

.yun-nav-btn:hover,
.yun-nav-link:hover {
  background: #ffffff8a;
  color: var(--yun-blue);
}

.yun-nav-btn:active,
.yun-nav-link:active {
  transform: scale(0.96);
}

.yun-nav-btn:focus-visible,
.yun-nav-link:focus-visible {
  outline: 3px solid var(--yun-blue);
  outline-offset: 2px;
}

.yun-hero {
  width: min(91%, 1480px);
  margin: auto;
  min-height: calc(100svh - clamp(74px, 11svh, 112px));
  padding: 1svh 0 5svh;
  display: flex;
  align-items: center;
  justify-content: space-between;
}

.yun-hero-copy {
  position: relative;
  z-index: 1;
  padding-left: 1.3vw;
}

.yun-hero-title {
  font-size: min(7.9vw, 13svh, 124px);
  line-height: 1.13;
  font-weight: 820;
  letter-spacing: -0.034em;
  margin: 0;
  color: var(--yun-ink);
}

.yun-hero-accent {
  color: var(--yun-blue);
}

.yun-hero-desc {
  font-size: clamp(17px, 1.78vw, 29px);
  line-height: 1.6;
  color: #344358;
  margin: 1.38em 0 1.7em;
}

.yun-hero-actions {
  display: flex;
  align-items: center;
  gap: 14px;
}

.yun-play {
  display: inline-flex;
  align-items: center;
  font: inherit;
  font-weight: 650;
  font-size: clamp(18px, 1.45vw, 26px);
  gap: 0.65em;
  border: 0;
  cursor: pointer;
  background: linear-gradient(170deg, #1385fa, #0053e3 68%);
  box-shadow: inset 0 2px 3px #ffffff75, inset 0 -1px 1px #0034b4, 0 9px 22px #006aff38;
  color: #fff;
  border-radius: 2em;
  padding: 0.82em 1.6em;
  transition: filter 0.16s ease, transform 0.16s ease;
}

.yun-play:hover {
  filter: brightness(0.95);
}

.yun-play:active {
  transform: scale(0.96);
}

.yun-play:focus-visible {
  outline: 3px solid var(--yun-blue);
  outline-offset: 3px;
}

@media (max-width: 960px), (max-aspect-ratio: 1/1) {
  .yun-header {
    height: 82px;
    width: 92%;
  }

  .yun-nav {
    font-size: 13.5px;
    padding: 4px;
  }

  .yun-nav-btn,
  .yun-nav-link {
    padding: 0 0.72em;
    min-height: 36px;
  }

  .yun-hero {
    min-height: auto;
    flex-direction: column;
    gap: 34px;
    text-align: center;
    padding: 4vw 0 10vw;
  }

  .yun-hero-copy {
    padding: 0;
  }

  .yun-hero-title {
    font-size: min(13.4vw, 90px);
  }

  .yun-hero-desc {
    font-size: clamp(16px, 4.4vw, 23px);
    margin: 1.15em 0 1.3em;
  }

  .yun-hero-actions {
    justify-content: center;
  }

  .yun-play {
    font-size: 17px;
  }
}

@media (max-width: 390px) {
  .yun-brand {
    font-size: 20px;
  }

  .yun-nav {
    font-size: 12.5px;
  }

  .yun-nav-btn,
  .yun-nav-link {
    padding: 0 0.56em;
  }
}

@media (prefers-reduced-transparency: reduce), (prefers-contrast: more) {
  .yun-nav {
    background: #fff;
    backdrop-filter: none;
    border-color: #7d92ad;
  }
}
</style>
