<script setup lang="ts">
import { useData } from 'vitepress'
import DefaultTheme from 'vitepress/theme'
import YunHome from './components/YunHome.vue'

const { frontmatter } = useData()
</script>

<template>
  <YunHome v-if="frontmatter.layout === 'yun-home'" />
  <DefaultTheme.Layout v-else />
</template>
