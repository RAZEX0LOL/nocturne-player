import { useState, useEffect } from 'react'
import { t } from '../i18n'
import { store, useStore } from '../state/store'
import { openAudioLink, webTransferProgress, type WebProgress } from '../platform'
import { Icon } from './Icon'

export function WebTrackForm({ onClose }: { onClose: () => void }) {
  const [url, setUrl] = useState('')
  const [busy, setBusy] = useState(false)
  const [message, setMessage] = useState('')
  const add = async (action: 'play' | 'queue' | 'download') => {
    if (busy) return
    setBusy(true)
    setMessage('')
    try {
      const error = await store.addWebTrack(url, action)
      if (error) setMessage(error)
      else onClose()
    } catch { setMessage(t('Не удалось открыть аудиофайл. Проверьте ссылку и подключение к интернету.')) }
    finally { setBusy(false) }
  }
  return (
    <form className="card space-y-3 p-4" onSubmit={event => { event.preventDefault(); void add('play') }}>
      <label className="block space-y-2">
        <span>{t('Ссылка на аудиофайл')}</span>
        <input className="field" type="url" autoFocus autoComplete="off" placeholder="https://…/music.mp3" value={url} onChange={event => setUrl(event.target.value)} />
      </label>
      <p className="text-sm text-secondary">{t('Слушайте по прямой ссылке или сохраните файл для прослушивания без сети.')}</p>
      <div className="flex flex-wrap gap-2">
        <button className="btn btn-accent" type="submit" disabled={busy || !url.trim()}>{t('Слушать')}</button>
        <button className="btn" type="button" disabled={busy || !url.trim()} onClick={() => void add('queue')}>{t('В очередь')}</button>
        <button className="btn" type="button" disabled={busy || !url.trim()} onClick={() => void add('download')}>{t('Скачать')}</button>
        <button className="btn" type="button" disabled={busy} onClick={onClose}>{t('Закрыть')}</button>
      </div>
      {(message || busy) && <p role="status" className="text-sm">{message || t('Открываю ссылку…')}</p>}
    </form>
  )
}

export function WebDownloadHistory() {
  const { webTracks } = useStore()
  const items = Object.values(webTracks).filter(track => track.transfer).sort((a, b) => b.transfer!.at - a.transfer!.at)
  const [error, setError] = useState<string>()
  const [progress, setProgress] = useState<Record<string, WebProgress>>({})
  const pending = items.filter(track => track.transfer?.state !== 'ready').map(track => track.song.id).join(',')
  const active = items.some(track => track.transfer?.state === 'loading')
  useEffect(() => {
    let closed = false
    const refresh = async () => {
      const result = await webTransferProgress(pending ? pending.split(',') : []).catch(() => ({}))
      if (!closed) setProgress(result)
    }
    void refresh()
    const timer = active ? setInterval(() => void refresh(), 750) : undefined
    return () => { closed = true; clearInterval(timer) }
  }, [pending, active])
  if (!items.length) return null
  return (
    <section className="space-y-2" aria-label={t('Загрузки по ссылке')}>
      <h2 className="section-title">{t('Загрузки по ссылке')}</h2>
      {items.map(track => {
        const status = track.transfer!.state
        const part = progress[track.song.id]
        const percent = part?.total && part.received ? Math.min(99, Math.floor(part.received * 100 / part.total)) : undefined
        return <div key={track.song.id} className="card flex flex-wrap items-center gap-3 p-3">
          <span className="min-w-0 flex-1 truncate" title={track.song.title}>{track.song.title}</span>
          <span className="text-sm text-secondary" role="status">{status === 'ready' ? t('Доступно без сети') : status === 'loading' ? (percent !== undefined ? percent + '%' : t('Загрузка…')) : track.transfer?.expired ? t('Ссылка недоступна') : t('Не удалось скачать')}</span>
          {status === 'failed' ? <button className="btn" onClick={async () => setError(await store.downloadWebTrack(track))}>{part?.resumable && percent !== undefined ? t('Продолжить с {n}%', {n: percent}) : t('Повторить')}</button> : status === 'ready' &&
            <button className="icon-btn" aria-label={t('Слушать')} onClick={() => void store.play([track.song], 0)}><Icon name="play" size={16} /></button>}
          {status === 'failed' && <>
            <button className="btn" onClick={() => void openAudioLink(track.url).catch(() => setError(t('Не удалось открыть ссылку.')))}>{t('Открыть ссылку')}</button>
            <button className="btn" onClick={() => void store.discardWebTransfer(track)}>{t('Удалить загрузку')}</button>
          </>}
        </div>
      })}
      {error && <p role="status" className="text-sm">{error}</p>}
    </section>
  )
}
