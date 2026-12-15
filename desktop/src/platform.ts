import type { Song } from './core/models'
import { t } from './i18n'

/**
 * Всё, что умеет только окно Tauri: файлы на диске, системные диалоги, загрузки.
 * В обычном браузере (при разработке интерфейса) эти возможности просто отсутствуют.
 */

export const isDesktop = () => typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window

async function invoke<T>(command: string, args: Record<string, unknown> = {}): Promise<T> {
  const { invoke: call } = await import('@tauri-apps/api/core')
  return call<T>(command, args)
}

export interface LocalTrack {
  id: string
  path: string
  title: string
  artist?: string
  album?: string
  albumArtist?: string
  disc?: number
  track?: number
  duration?: number
  cover?: string
  automatic?: boolean
  size?: number
}

export interface DownloadedTrack {
  measuredDuration?: number
  id: string
  path: string
  song: Song
  /** Обложка, сохранённая рядом с треком: она открывается и без сети. */
  cover?: string
  automatic?: boolean
  size?: number
}

/** Адрес, по которому окно может прочитать файл с диска (протокол asset). */
export async function fileSource(path: string): Promise<string> {
  const { convertFileSrc } = await import('@tauri-apps/api/core')
  return convertFileSrc(path)
}

export async function localLibrary(): Promise<{ folder?: string; tracks: LocalTrack[] }> {
  if (!isDesktop()) return { tracks: [] }
  return invoke('local_library')
}

export async function importItems(paths: string[]): Promise<{ added: number; skipped: number; failed: string[] }> {
  return invoke('import_items', { paths })
}

export async function pickPlaylistPackage() {
  const { open } = await import('@tauri-apps/plugin-dialog')
  return open({ multiple: false, filters: [{ name: 'Nocturne Player', extensions: ['nocturneplaylist'] }] })
}

export const previewPlaylistPackage = (path: string) => invoke<{name: string; tracks: number}>('preview_playlist_package', {path})
export const importPlaylistPackage = (path: string) => invoke<{name: string; ids: string[]}>('import_playlist_package', {path})
export const exportPlaylistPackage = (name: string, paths: string[]) => invoke<boolean>('export_playlist_package', {name, paths})

export async function removeLocal(path: string) {
  await invoke('remove_local', { path })
}

/** Системный выбор файлов или папки; пустой список, если человек передумал. */
export async function pick(kind: 'files' | 'folder'): Promise<string[]> {
  const { open } = await import('@tauri-apps/plugin-dialog')
  const result = await open(
    kind === 'folder'
      ? { directory: true, multiple: false }
      : {
          multiple: true,
          filters: [{ name: t('Музыка'), extensions: ['mp3', 'm4a', 'aac', 'flac', 'wav', 'aif', 'aiff', 'ogg', 'opus'] }],
        },
  )
  if (!result) return []
  return Array.isArray(result) ? result : [result]
}

export async function openSoundSettings() {
  if (!isDesktop()) return false
  return invoke<void>('open_sound_settings').then(() => true, () => false)
}

export async function openFolder(path: string) {
  const { openPath } = await import('@tauri-apps/plugin-opener')
  await openPath(path)
}

export async function downloadTrack(url: string, song: Song, account: string, coverUrl?: string, automatic = false, limitBytes?: number): Promise<DownloadedTrack> {
  return invoke('download_track', { url, id: song.id, song, account, coverUrl, automatic, limitBytes })
}

export interface WebProgress {received: number; total?: number; resumable: boolean}
export async function webTransferProgress(ids: string[]) {
  return isDesktop() && ids.length ? (await invoke<Record<string, WebProgress>>('web_transfer_progress', {ids}) ?? {}) : {}
}

export async function openAudioLink(url: string) {
  const { openUrl } = await import('@tauri-apps/plugin-opener')
  if (/^https?:\/\//i.test(url)) await openUrl(url)
}

export async function downloads(account: string): Promise<DownloadedTrack[]> {
  if (!isDesktop()) return []
  return invoke('downloads', { account })
}

export async function removeDownload(id: string, account: string) {
  await invoke('remove_download', { id, account })
}

/** Цвета обложки считает Rust: картинка с сервера не обязана разрешать окну читать свои пиксели. */
export async function coverPalette(source: { url?: string; path?: string }) {
  // В браузере при разработке интерфейса Rust нет: цвета грубо считаются по картинке, чтобы
  // полноэкранный плеер можно было посмотреть и там. В сборку этот код не попадает.
  if (!isDesktop()) return import.meta.env.DEV && source.url ? previewPalette(source.url) : undefined
  return invoke<{ accent: string; colors: string[]; base: string } | null>('cover_palette', source).then(
    (palette) => palette ?? undefined,
    () => undefined,
  )
}

/** Версия установленного приложения; в браузере при разработке — из package.json не берём, её нет. */
export async function appVersion(): Promise<string | undefined> {
  if (!isDesktop()) return undefined
  const { getVersion } = await import('@tauri-apps/api/app')
  return getVersion()
}

export interface PendingUpdate {
  version: string
  notes?: string
  install: () => Promise<void>
}

/**
 * Обновление приложения. Файлы и подпись лежат на своём сервере (см. scripts/release.sh);
 * в обычном браузере при разработке интерфейса обновляться нечему.
 */
export async function checkForUpdate(): Promise<PendingUpdate | undefined> {
  if (!isDesktop()) return undefined
  const { check } = await import('@tauri-apps/plugin-updater')
  const update = await check()
  if (!update) return undefined
  return {
    version: update.version,
    notes: update.body,
    install: async () => {
      await update.downloadAndInstall()
      const { relaunch } = await import('@tauri-apps/plugin-process')
      await relaunch()
    },
  }
}

async function previewPalette(url: string) {
  const image = new Image()
  image.crossOrigin = 'anonymous'
  image.src = url
  await image.decode().catch(() => undefined)
  const canvas = document.createElement('canvas')
  canvas.width = canvas.height = 24
  const context = canvas.getContext('2d')
  if (!context || !image.naturalWidth) return undefined
  context.drawImage(image, 0, 0, 24, 24)
  const [r, g, b] = Array.from(context.getImageData(12, 12, 1, 1).data)
  const hex = `#${[r, g, b].map((value) => (value ?? 0).toString(16).padStart(2, '0')).join('')}`
  return { accent: hex, colors: [hex], base: '#15121c' }
}

export interface NavidromeLogin {
  server: string
  username: string
  password: string
}

/**
 * Собственный API Navidrome (правила умных плейлистов). В приложении запрос идёт через Rust —
 * Navidrome не обязан пускать окно к своему API; в браузере при разработке — напрямую.
 */
export async function navidromeApi<T>(login: NavidromeLogin, method: string, path: string, body?: unknown): Promise<T> {
  if (isDesktop()) return invoke<T>('navidrome_api', { login, method, path, body })
  const base = login.server.replace(/\/$/, '')
  const auth = await fetch(`${base}/auth/login`, {
    method: 'POST', redirect: 'error',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ username: login.username, password: login.password }),
  })
  if (!auth.ok) throw new Error(`Navidrome ${auth.status}`)
  const { token } = (await auth.json()) as { token: string }
  const response = await fetch(`${base}${path}`, {
    method, redirect: 'error',
    headers: { 'X-ND-Authorization': `Bearer ${token}`, ...(body ? { 'Content-Type': 'application/json' } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  })
  if (!response.ok) throw new Error(`Navidrome ${response.status}`)
  const text = await response.text()
  return (text ? JSON.parse(text) : null) as T
}

export async function unmeteredNetwork(): Promise<boolean> {
  return isDesktop() ? invoke<boolean>('network_unmetered') : false
}

export async function saveYearCard(bytes: Uint8Array, year: number) {
  return invoke<boolean>('save_year_card', { year, bytes: Array.from(bytes) })
}

export async function recapTick(): Promise<import('./core/recap-clock').RecapTick> {
  if (isDesktop()) return { elapsed: await invoke<number>('recap_uptime') }
  return { elapsed: performance.now(), wall: Date.now() }
}
