import './year.css'
import { useEffect, useState } from 'react'
import type { RankedSong } from '../core/year-in-music'
import { t } from '../i18n'
import { isLocalId } from '../core/source'
import { coverUrl, store, useStore } from '../state/store'
import { Cover } from './Cover'
import { Icon } from './Icon'
import { shareYearCard } from './year-card'

type Summary = Awaited<ReturnType<typeof store.yearInMusic>>

export function YearEntry({ year }: { year: number }) {
  const {client, playing, confirmedRecapYear} = useStore()
  const owner = client?.credentials.account ?? 'on-device'
  const [last, setLast] = useState<{owner:string; track?: RankedSong}>()
  useEffect(() => {
    if (playing || confirmedRecapYear !== year) return
    const controller = new AbortController()
    void store.yearInMusic(year,controller.signal).then(result => {
      if (!controller.signal.aborted) setLast({owner, track:result.ranked[0]})
    }).catch(() => {})
    return () => controller.abort()
  },[owner,year,playing,confirmedRecapYear])
  const top = confirmedRecapYear === year && last?.owner === owner ? last.track : undefined
  return <button className="year-entry" onClick={() => store.open({kind:'year'})}>
    <span className="year-entry-record" aria-hidden="true">{top?.song.coverArt && <Cover id={top.song.coverArt} size={24} rounded="rounded-full"/>}</span>
    <span className="year-entry-name"><strong>{t('Мой год в музыке')}</strong>
      {top?.song.title && <small>{top.song.title}{top.song.artist && ' · ' + top.song.artist}</small>}</span>
    <span className="year-digits">{year}</span><Icon name="chevronRight" size={16}/>
  </button>
}

export function YearDestination() {
  const {confirmedRecapYear, recapCheck} = useStore()
  if (confirmedRecapYear !== undefined) return <YearInMusic key={confirmedRecapYear} seasonYear={confirmedRecapYear}/>
  return <section className="year-page">
    <h1 className="room-page-title">{t('Мой год в музыке')}</h1>
    <p role="status">{t(recapCheck === 'checking' ? 'Проверяем дату…' : recapCheck === 'closed'
      ? 'Итоги доступны с 1 по 31 декабря по UTC.' : 'Чтобы открыть итоги, подключись к интернету и попробуй ещё раз.')}</p>
    {recapCheck === 'unavailable' && <button className="btn" onClick={() => void store.checkRecapTime()}>{t('Повторить')}</button>}
  </section>
}

function YearInMusic({ seasonYear }: { seasonYear: number }) {
  const {client, offline, settings, local} = useStore()
  const [year, setYear] = useState(seasonYear)
  const [page, setPage] = useState(0)
  const [visibleTracks, setVisibleTracks] = useState(50)
  const [refresh, setRefresh] = useState(0)
  const [result, setResult] = useState<{ key: string; data: Summary }>()
  const [working, setWorking] = useState(true)
  const [error, setError] = useState(false)
  const [exportError, setExportError] = useState(false)
  const [sharing, setSharing] = useState(false)
  const key = JSON.stringify([client?.credentials.account, year])
  const data = result?.key === key ? result.data : undefined
  const locale = settings.language === 'auto' ? navigator.language : settings.language
  useEffect(() => {
    const controller = new AbortController()
    setWorking(true); setError(false)
    void store.yearInMusic(year, controller.signal, refresh > 0).then(data => {
      if (!controller.signal.aborted) setResult({key, data})
    }).catch(() => { if (!controller.signal.aborted) setError(true) })
      .finally(() => { if (!controller.signal.aborted) setWorking(false) })
    return () => controller.abort()
  }, [year, key, refresh, client, offline])
  const refreshHistory = () => {
    setWorking(true)
    setRefresh(request => request + 1)
  }
  const selectYear = (next: number) => { setYear(next); setPage(0); setVisibleTracks(50); setRefresh(0); setExportError(false) }
  const saved = store.savedYearPlaylist(year)
  const top = data?.ranked[0]
  const localIds = new Set(local.map(song => song.id))
  const available = data?.ranked.filter(item => item.availableMetadata && (!isLocalId(item.song.id) || localIds.has(item.song.id))) ?? []
  const playable = available.map(item => item.song).filter(song => store.isPlayable(song))
  const day = (time: number) => new Date(time).toLocaleDateString(locale, {day:'numeric', month:'short', year:'numeric'})
  const range = data && Number.isFinite(data.first) ? [day(data.first), day(data.last)].filter((d,i,all) => all.indexOf(d) === i).join(' — ') : ''
  const monthName = (month: number) => new Date(year, month, 1).toLocaleDateString(locale, {month:'long'})
  const titleOf = (item: RankedSong) => item.song.title || t('Трек недоступен')
  const sections = ['Трек года', 'Год по месяцам', 'Плейлист года']
  const playButton = (item: RankedSong) => <button className="btn btn-accent" disabled={!item.availableMetadata || !store.isPlayable(item.song)} onClick={() => void store.play([item.song], 0)}>
    <Icon name="play" size={15}/>{t('Слушать')}</button>
  const peak = data?.months.reduce<(NonNullable<typeof data>['months'][number]) | undefined>((best,item) => !best || item.count >= best.count ? item : best, undefined)
  const monthMax = Math.max(1,...(data?.months.map(month => month.count) ?? []))
  return <section className="year-page" aria-busy={working} data-year-recap>
    <header className="year-heading"><h1 className="room-page-title">{t('Мой год в музыке')}</h1>
      <div className="year-selector">
        <button className="icon-btn" aria-label={t('Предыдущий год')} disabled={year <= 1970} onClick={() => selectYear(year - 1)}><Icon name="chevronLeft" size={16}/></button>
        <span className="year-digits" aria-live="polite">{year}</span>
        <button className="icon-btn" aria-label={t('Следующий год')} disabled={year >= seasonYear} onClick={() => selectYear(year + 1)}><Icon name="chevronRight" size={16}/></button>
      </div>
    </header>
    {range && <p className="year-source">{t(data?.imported ? 'Устройство и Navidrome' : 'На этом устройстве')} · {range}</p>}
    {client?.supportsListeningHistory && !offline && <button className="btn" disabled={working || sharing} onClick={refreshHistory}>
      <Icon name="refresh" size={14}/>{t(working && refresh ? 'Загружаю…' : data?.imported ? 'Обновить историю Navidrome' : 'Добавить историю Navidrome')}</button>}
    {error && <p role="alert">{t('Не удалось прочитать историю прослушиваний.')} <button className="btn" disabled={working || sharing} onClick={refreshHistory}>{t('Повторить')}</button></p>}
    {data?.unavailable && <p className="year-source" role="status">{t('История Navidrome недоступна. Для импорта нужен Navidrome 0.64 или новее.')}</p>}
    {data?.historyError && <p role="status">{t('Не все прослушивания удалось сохранить на устройстве.')}</p>}
    {!data && working && <p role="status">{t('Загружаю…')}</p>}
    {data && !top && <div className="year-empty">
      <Icon name="album" size={48}/><h2>{t('Здесь появится твой трек года')}</h2>
      <p>{t('Продолжай слушать музыку в Nocturne. Итоги собираются из сохранённых прослушиваний за выбранный год.')}</p>
      {data.seconds >= 60 && <p>{t('Минут на этом устройстве: {n}', {n: Math.floor(data.seconds/60)})}</p>}
    </div>}
    {data && top && <>
      <nav className="year-tabs" aria-label={t('Итоги года')}>{sections.map((label,i) => <button key={label} aria-current={page === i ? 'step' : undefined}
        onClick={() => setPage(i)}>{t(label)}</button>)}</nav>
      {page === 0 && <article className="year-hero">
        <div className="year-record"><Cover id={top.song.coverArt} size={160} rounded="rounded-full"/></div>
        <div className="year-hero-text"><p className="year-eyebrow">{t('Трек года')}</p><h2>{titleOf(top)}</h2>
          {top.song.artist && <p className="year-artist">{top.song.artist}</p>}<p>{t('Прослушиваний: {n}', {n:top.count})}</p>
          {playButton(top)}</div>
      </article>}
      {page === 1 && <div className="year-details">
        <div className="year-stats">
          <div><strong>{data.days}</strong><span>{t('Дней с музыкой')}</span></div>
          <div><strong>{data.count}</strong><span>{t('Прослушивания')}</span></div>
          {data.seconds > 0 && <div><strong>{Math.floor(data.seconds / 60) || '<1'}</strong><span>{t('Минут на этом устройстве')}</span></div>}
          {peak && <div><strong>{monthName(peak.month)}</strong><span>{t('Самый активный месяц')}</span></div>}
          {!!data.artists.length && <div><strong>{data.artists[0]![0]}</strong><span>{t('Исполнитель года')}</span></div>}
        </div>
        <h2 className="section-title">{t('Год по месяцам')}</h2>
        <ul className="year-months">{data.months.map(item => <li key={item.month}>
          <div><strong>{monthName(item.month)}</strong><span>{titleOf(item.top)}{item.top.song.artist && ' · ' + item.top.song.artist}</span>
          {item.artist && <span>{t('Исполнитель месяца')} · {item.artist}</span>}
          <div className="year-bar" aria-hidden="true"><i style={{width: item.count / monthMax * 100 + '%'}}/></div></div>
          <span>{t('Прослушиваний: {n}', {n:item.count})}</span>{playButton(item.top)}
        </li>)}</ul>
      </div>}
      {page === 2 && <div className="year-details">
        <h2 className="room-page-title">{t('Мой {year}', {year})}</h2>
        <div className="flex flex-wrap gap-2"><button className="btn btn-accent" disabled={!playable.length} onClick={() => void store.play(playable,0,false)}><Icon name="play" size={15}/>{t('Слушать')}</button>
          <button className="btn" disabled={working || !available.length} onClick={() => store.saveYearPlaylist(year,available.map(item => item.song))}><Icon name="playlistAdd" size={15}/>{t(saved ? 'Открыть плейлист' : 'Сохранить плейлист')}</button>
          <button className="btn" disabled={working || sharing} onClick={async () => {
            setExportError(false); setSharing(true)
            try {
              const metrics = [data.seconds >= 60 ? t('Минут на этом устройстве: {n}', {n: Math.floor(data.seconds/60)}) : t('Прослушиваний: {n}', {n:data.count}),
                ...(data.artists.length ? [t('Исполнителей: {n}', {n:data.artists.length})] : [])]
              const art = await coverUrl(top.song.coverArt, offline ? undefined : client, 300).catch(() => undefined)
              if (!await store.hasRecapAccess()) return
              await shareYearCard(year, titleOf(top), top.song.artist, metrics.join(' · '), range, art)
            }
            catch {setExportError(true)} finally {setSharing(false)}
          }}><Icon name="download" size={15}/>{t('Поделиться карточкой')}</button></div>
        {exportError && <p role="alert">{t('Не удалось сохранить карточку.')}</p>}
        {available.length !== data.ranked.length && <p className="year-source">{t('В плейлист войдут треки, доступные в медиатеке.')}</p>}
        <ol className="year-list">{data.ranked.slice(0,visibleTracks).map(({song,count,availableMetadata},i) => <li key={song.id}>
          <span>{i+1}</span><Cover id={song.coverArt} size={40}/><div><strong>{song.title || t('Трек недоступен')}</strong><small>{song.artist}</small></div>
          <span>{count}×</span><button className="icon-btn" aria-label={t('Слушать {name}', {name:song.title})} disabled={!availableMetadata || !store.isPlayable(song)} onClick={() => void store.play([song],0)}><Icon name="play" size={14}/></button>
        </li>)}</ol>
        {data.ranked.length > visibleTracks && <button className="btn justify-self-start" onClick={() => setVisibleTracks(n => n + 50)}>{t('Показать ещё')}</button>}
      </div>}
    </>}
  </section>
}
