import type { ClientPlatformRelease } from '@yunlefun/types'
import { CLIENT_RELEASE_BASE_URL, parseClientReleaseManifest } from '@yunlefun/types'
import { onMounted, ref } from 'vue'

export interface PadDownloadAsset {
  id: string
  kind: string
  arch: string
  label: string
  url: string
}

export interface PadPlatformRelease {
  version: string
  minimumVersion?: string
  assets: PadDownloadAsset[]
}

export interface PadReleasesState {
  iosTestFlightUrl: string
  macos: PadPlatformRelease
  windows: PadPlatformRelease | null
  android: PadPlatformRelease | null
}

const PRODUCT = 'pad'
const MANIFEST_URL = `${CLIENT_RELEASE_BASE_URL}/${PRODUCT}/clients-latest.json`

export const DEFAULT_PAD_RELEASES: PadReleasesState = {
  iosTestFlightUrl: 'https://testflight.apple.com/join/7fDMkuy6',
  macos: {
    version: '0.1.1',
    minimumVersion: 'macOS 14.0 或更高版本（Apple 已公证）',
    assets: [{
      id: 'macos-dmg-fallback',
      kind: 'dmg',
      arch: 'universal',
      label: '下载 v0.1.1 DMG',
      url: 'https://github.com/YunLeFun/pad/releases/download/v0.1.1/YunPadMac-0.1.1.dmg',
    }],
  },
  windows: null,
  android: null,
}

function toPadRelease(release?: ClientPlatformRelease): PadPlatformRelease | null {
  if (!release)
    return null
  return {
    version: release.version,
    minimumVersion: release.minimumVersion,
    assets: release.assets.map(({ id, kind, arch, label, url }) => ({ id, kind, arch, label, url })),
  }
}

const cached = ref<PadReleasesState>(DEFAULT_PAD_RELEASES)
let fetchPromise: Promise<void> | null = null

export function usePadReleases() {
  onMounted(() => {
    if (fetchPromise || typeof fetch !== 'function')
      return
    const controller = new AbortController()
    const timer = setTimeout(() => controller.abort(), 4000)
    fetchPromise = fetch(MANIFEST_URL, { credentials: 'omit', signal: controller.signal })
      .then(async (res) => {
        if (!res.ok)
          return
        const data: unknown = await res.json()
        const manifest = parseClientReleaseManifest(data, PRODUCT)
        if (!manifest)
          return
        cached.value = {
          iosTestFlightUrl: DEFAULT_PAD_RELEASES.iosTestFlightUrl,
          macos: toPadRelease(manifest.platforms.macos) ?? DEFAULT_PAD_RELEASES.macos,
          windows: toPadRelease(manifest.platforms.windows),
          android: toPadRelease(manifest.platforms.android),
        }
      })
      .catch(() => {})
      .finally(() => clearTimeout(timer))
  })
  return cached
}
