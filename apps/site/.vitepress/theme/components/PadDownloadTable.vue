<script setup lang="ts">
import { usePadReleases } from '../composables/usePadReleases'

const releases = usePadReleases()
</script>

<template>
  <table>
    <thead>
      <tr>
        <th>平台</th>
        <th>要求</th>
        <th>获取方式</th>
      </tr>
    </thead>
    <tbody>
      <tr>
        <td><strong>iPhone / iPad</strong></td>
        <td>iOS 17.0 或更高版本</td>
        <td>
          <a :href="releases.iosTestFlightUrl" target="_blank" rel="noopener noreferrer">
            通过 TestFlight 加入
          </a>
        </td>
      </tr>
      <tr>
        <td><strong>Mac 菜单栏伴侣端</strong></td>
        <td>{{ releases.macos.minimumVersion || 'macOS 14.0 或更高版本（Apple 已公证）' }}</td>
        <td>
          <template v-for="(asset, idx) in releases.macos.assets" :key="asset.id">
            <span v-if="idx > 0"> · </span>
            <a :href="asset.url" target="_blank" rel="noopener noreferrer">
              {{ asset.label }}（v{{ releases.macos.version }}）
            </a>
          </template>
        </td>
      </tr>
      <tr v-if="releases.windows">
        <td><strong>Windows 宿主端</strong></td>
        <td>{{ releases.windows.minimumVersion || 'Windows 10/11' }}</td>
        <td>
          <template v-for="(asset, idx) in releases.windows.assets" :key="asset.id">
            <span v-if="idx > 0"> · </span>
            <a :href="asset.url" target="_blank" rel="noopener noreferrer">
              {{ asset.label }}（v{{ releases.windows.version }}）
            </a>
          </template>
        </td>
      </tr>
      <tr v-if="releases.android">
        <td><strong>Android 客户端</strong></td>
        <td>{{ releases.android.minimumVersion || 'Android 9.0+' }}</td>
        <td>
          <template v-for="(asset, idx) in releases.android.assets" :key="asset.id">
            <span v-if="idx > 0"> · </span>
            <a :href="asset.url" target="_blank" rel="noopener noreferrer">
              {{ asset.label }}（v{{ releases.android.version }}）
            </a>
          </template>
        </td>
      </tr>
    </tbody>
  </table>
</template>
