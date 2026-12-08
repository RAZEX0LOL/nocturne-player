/** Модели библиотеки. Поля повторяют ответ OpenSubsonic: необязательное здесь действительно необязательное. */

export interface ReplayGain {
  trackGain?: number
  albumGain?: number
  trackPeak?: number
  albumPeak?: number
}

export interface Song {
  id: string
  title: string
  artist?: string
  /** Есть у треков с сервера: по нему из плеера открывается страница исполнителя. */
  artistId?: string
  album?: string
  albumId?: string
  /** Альбом, из которого запущен локальный трек. Исходные теги файла хранятся отдельно. */
  deviceAlbumId?: string
  coverArt?: string
  /** Секунды, дробные: сервер отдаёт длительность с долями. */
  duration?: number
  suffix?: string
  bitRate?: number
  samplingRate?: number
  bitDepth?: number
  size?: number
  created?: string
  updated?: string
  changed?: string
  track?: number
  starred?: string
  userRating?: number
  genre?: string
  year?: number
  playCount?: number
  /** Только у интернет-радио: прямой адрес потока, мимо Navidrome. */
  streamUrl?: string
  replayGain?: ReplayGain
}

/** Длительность относится к файлу текущего аккаунта и версии записи в каталоге. */
type MeasuredCopy = { song: Song; measuredDuration?: number }

export function measuredCopyDuration(song: Song, copy?: MeasuredCopy): number | undefined {
  const seconds = copy?.measuredDuration
  if (!copy || seconds === undefined || !Number.isFinite(seconds) || seconds <= 0 || song.streamUrl) return
  const saved = copy.song
  return song.id === saved.id && song.size === saved.size && song.created === saved.created &&
    song.updated === saved.updated && song.changed === saved.changed &&
    song.suffix === saved.suffix && song.duration === saved.duration ? seconds : undefined
}

export function displayDuration(song: Song, copy?: MeasuredCopy): number | undefined {
  return measuredCopyDuration(song, copy) ?? song.duration
}

export interface Album {
  id: string
  name: string
  artist?: string
  artistId?: string
  coverArt?: string
  songCount?: number
  year?: number
  starred?: string
  genre?: string
}

export interface Artist {
  id: string
  name: string
  albumCount?: number
  coverArt?: string
}

export interface Playlist {
  device?: boolean
  id: string
  name: string
  songCount?: number
  coverArt?: string
  /** Длительность всего плейлиста в секундах. */
  duration?: number
  comment?: string
  owner?: string
}

/** Сведения об исполнителе из Last.fm через Navidrome: биография, фото, похожие исполнители. */
export interface ArtistInfo {
  biography?: string
  largeImageUrl?: string
  similarArtist?: Artist[]
}

export interface Genre {
  value: string
  albumCount?: number
  songCount?: number
}

export interface RadioStation {
  id: string
  name: string
  streamUrl: string
}

export interface LyricLine {
  start?: number
  value: string
}

export interface StructuredLyrics {
  lang?: string
  synced: boolean
  line?: LyricLine[]
}

/** Ошибка, которую не стыдно показать человеку: подробности сервера наружу не выносим. */
export class MusicError extends Error {
  constructor(message: string, readonly kind: 'auth' | 'server' | 'network' | 'address' = 'server') {
    super(message)
    this.name = 'MusicError'
  }
}
