import type { View } from '../state/store'
import type { IconName } from './Icon'

interface Section {
  view: View
  /** Русское название как ключ: перевод берётся при показе, иначе смена языка не доходит до меню. */
  label: string
  icon: IconName
}

export const HOME: Section = { view: { kind: 'home' }, label: 'Главная', icon: 'home' }
export const SEARCH: Section = { view: { kind: 'search' }, label: 'Поиск', icon: 'search' }
export const LOCAL: Section = { view: { kind: 'local' }, label: 'На компьютере', icon: 'computer' }
const DOWNLOADS: Section = { view: { kind: 'downloads' }, label: 'Загрузки', icon: 'download' }
const SERVER: Section[] = [
  { view: { kind: 'albums' }, label: 'Альбомы', icon: 'album' },
  { view: { kind: 'artists' }, label: 'Артисты', icon: 'artist' },
  { view: { kind: 'playlists' }, label: 'Плейлисты', icon: 'playlist' },
  { view: { kind: 'favorites' }, label: 'Избранное', icon: 'heart' },
  { view: { kind: 'genres' }, label: 'Жанры', icon: 'genre' },
  { view: { kind: 'radio' }, label: 'Радио', icon: 'radio' },
]

/** Без сервера — только своя музыка; без связи — то, что на диске; иначе всё. */
export function sectionsFor(serverless: boolean, offline: boolean): Section[] {
  if (serverless) return [{ ...HOME, label: 'Обзор' }, LOCAL, DOWNLOADS, SEARCH, ...SERVER.filter((section) => ['playlists', 'favorites'].includes(section.view.kind))]
  if (offline) return [HOME, LOCAL, DOWNLOADS, SEARCH, ...SERVER.filter((section) => ['playlists', 'favorites'].includes(section.view.kind))]
  return [HOME, SEARCH, LOCAL, DOWNLOADS, ...SERVER]
}
