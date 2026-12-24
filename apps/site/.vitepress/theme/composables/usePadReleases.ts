/** Canonical v1 manifest consumer (mirrored from @yunlefun/types once published to npm). */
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

const MANIFEST_URL = 'https://dl.yunle.fun/pad/clients-latest.json'
const BASE_PREFIX = 'https://dl.yunle.fun/pad'
const PRODUCT = 'pad'
const PLATFORM_TAG_RE: Record<'macos' | 'windows' | 'android', RegExp> = {
  macos: /^macos-v(\d{1,5})\.(\d{1,5})\.(\d{1,5})$/,
  windows: /^windows-v(\d{1,5})\.(\d{1,5})\.(\d{1,5})$/,
  android: /^android-v(\d{1,5})\.(\d{1,5})\.(\d{1,5})$/,
}
const PLATFORM_KINDS: Record<'macos' | 'windows' | 'android', ReadonlySet<string>> = {
  macos: new Set(['dmg', 'pkg', 'zip']),
  windows: new Set(['installer', 'portable', 'msix', 'zip']),
  android: new Set(['apk']),
}
const ARCHES = new Set(['universal', 'arm64', 'x64', 'x86'])
const FILE_NAME_RE = /^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$/
const SHA256_RE = /^[0-9a-f]{64}$/
const ASSET_ID_RE = /^[a-z0-9][a-z0-9-]{0,63}$/
const ISO_DATE_RE = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})$/
const MAX_ASSET_BYTES = 4 * 1024 * 1024 * 1024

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

function isRecord(value: unknown): value is Record<string, unknown> {
  return Boolean(value) && typeof value === 'object' && !Array.isArray(value)
}

function parsePlatform(raw: unknown, platform: 'macos' | 'windows' | 'android'): PadPlatformRelease | null {
  if (!isRecord(raw))
    return null
  const tag = typeof raw.tag === 'string' ? raw.tag : ''
  const match = PLATFORM_TAG_RE[platform].exec(tag)
  if (!match)
    return null
  const version = `${match[1]}.${match[2]}.${match[3]}`
  if (raw.version !== version || raw.prerelease !== false)
    return null
  if (typeof raw.publishedAt !== 'string' || !ISO_DATE_RE.test(raw.publishedAt) || !Number.isFinite(Date.parse(raw.publishedAt)))
    return null
  if (platform === 'android' && (typeof raw.versionCode !== 'number' || !Number.isSafeInteger(raw.versionCode) || raw.versionCode <= 0))
    return null
  const prefix = `${BASE_PREFIX}/${tag}`
  if (raw.checksumsUrl !== `${prefix}/SHA256SUMS.txt`)
    return null
  if (!Array.isArray(raw.assets) || raw.assets.length < 1 || raw.assets.length > 16)
    return null
  const seenIds = new Set<string>()
  const seenFiles = new Set<string>()
  const assets: PadDownloadAsset[] = []
  for (const item of raw.assets) {
    if (!isRecord(item))
      return null
    if (typeof item.id !== 'string' || !ASSET_ID_RE.test(item.id) || seenIds.has(item.id))
      return null
    seenIds.add(item.id)
    if (typeof item.kind !== 'string' || !PLATFORM_KINDS[platform].has(item.kind))
      return null
    if (typeof item.arch !== 'string' || !ARCHES.has(item.arch))
      return null
    if (typeof item.label !== 'string' || !item.label.trim() || item.label.length > 64)
      return null
    if (typeof item.fileName !== 'string' || !FILE_NAME_RE.test(item.fileName) || item.fileName.includes('..') || item.fileName.includes('%'))
      return null
    if (seenFiles.has(item.fileName))
      return null
    seenFiles.add(item.fileName)
    if (item.url !== `${prefix}/${item.fileName}`)
      return null
    if (typeof item.size !== 'number' || !Number.isSafeInteger(item.size) || item.size < 1 || item.size > MAX_ASSET_BYTES)
      return null
    if (typeof item.sha256 !== 'string' || !SHA256_RE.test(item.sha256))
      return null
    assets.push({ id: item.id, kind: item.kind, arch: item.arch, label: item.label.trim(), url: item.url })
  }
  const minimumVersion = typeof raw.minimumVersion === 'string' && raw.minimumVersion.trim() && raw.minimumVersion.length <= 64
    ? raw.minimumVersion.trim()
    : undefined
  return { version, minimumVersion, assets }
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
        if (!isRecord(data) || data.schemaVersion !== 1 || data.product !== PRODUCT || !isRecord(data.platforms))
          return
        const macos = parsePlatform(data.platforms.macos, 'macos')
        const windows = parsePlatform(data.platforms.windows, 'windows')
        const android = parsePlatform(data.platforms.android, 'android')
        cached.value = {
          iosTestFlightUrl: DEFAULT_PAD_RELEASES.iosTestFlightUrl,
          macos: macos ?? DEFAULT_PAD_RELEASES.macos,
          windows,
          android,
        }
      })
      .catch(() => {})
      .finally(() => clearTimeout(timer))
  })
  return cached
}
