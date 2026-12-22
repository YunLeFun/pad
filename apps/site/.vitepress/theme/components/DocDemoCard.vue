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
  margin: 22px 0;
  padding: clamp(14px, 2.2vw, 22px);
  border-radius: 26px;
  background: var(--yun-glass-solid);
  border: 1px solid var(--yun-border);
  box-shadow: var(--yun-edge);
  backdrop-filter: blur(20px) saturate(140%);
  -webkit-backdrop-filter: blur(20px) saturate(140%);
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
  color: var(--yun-subtle);
  text-align: center;
}

@media (max-width: 760px) {
  .yun-doc-card {
    padding: 14px;
    border-radius: 20px;
  }
}
</style>
