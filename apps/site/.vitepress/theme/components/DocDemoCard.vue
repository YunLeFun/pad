<script setup lang="ts">
interface Props {
  caption?: string
}

const props = defineProps<Props>()
</script>

<template>
  <figure class="yun-doc-card">
    <div class="yun-doc-card-body">
      <slot />
    </div>
    <figcaption v-if="props.caption" class="yun-doc-card-caption">
      {{ props.caption }}
    </figcaption>
  </figure>
</template>

<style scoped>
.yun-doc-card {
  margin: 28px 0;
  padding: 20px;
  border-radius: 20px;
  background: var(--yun-surface);
  border: 1px solid var(--yun-hairline);
  box-shadow: var(--yun-shadow-card);
}

.yun-doc-card-body :deep(.yun-exhibit) {
  grid-template-columns: 1.24fr 1fr;
  gap: 24px;
}

.yun-doc-card-body :deep(.yun-details-title) {
  margin-top: 0;
  border-top: 0;
  padding-top: 0;
  font-size: clamp(20px, 2vw, 24px);
}

.yun-doc-card-body :deep(.yun-theater),
.yun-doc-card-body :deep(.yun-details) {
  height: 416px;
}

@media (max-width: 760px) {
  .yun-doc-card-body :deep(.yun-exhibit) {
    grid-template-columns: 1fr;
    gap: 14px;
  }

  .yun-doc-card-body :deep(.yun-theater) {
    height: 356px;
  }

  .yun-doc-card-body :deep(.yun-details) {
    height: auto;
  }
}

.yun-doc-card-caption {
  margin-top: 12px;
  font-size: 13px;
  color: var(--vp-c-text-3);
  text-align: center;
}

@media (max-width: 760px) {
  .yun-doc-card {
    padding: 14px;
    border-radius: 16px;
  }
}

@media (prefers-reduced-transparency: reduce), (prefers-contrast: more) {
  .yun-doc-card {
    background: #ffffff;
  }
}
</style>
