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
  return <button className="year-entry year-artwork" onClick={() => store.open({kind:'year'})}>
    <span className="year-entry-copy">
      <span className="year-entry-year">{year}</span>
      <strong>{t('Мой год в музыке')}</strong>
      {top?.song.title && <span className="year-entry-track">{top.song.title}{top.song.artist && ' · ' + top.song.artist}</span>}
    </span>
    <span className="year-entry-arrow"><Icon name="chevronRight" size={18}/></span>
  </button>
}

export function YearDestination() {
  const {confirmedRecapYear, recapCheck} = useStore()
  if (confirmedRecapYear !== undefined) return <YearInMusic key={confirmedRecapYear} seasonYear={confirmedRecapYear}/>
  return <section className="year-page">
    <article className="year-artwork year-message">
      <div className="year-message-copy">
        <h1>{t('Мой год в музыке')}</h1>
        <p role="status">{t(recapCheck === 'checking' ? 'Проверяем дату…' : recapCheck === 'closed'
          ? 'Итоги доступны с 1 по 31 декабря по UTC.' : 'Чтобы открыть итоги, подключись к интернету и попробуй ещё раз.')}</p>
        {recapCheck === 'unavailable' && <button className="year-action year-primary" onClick={() => void store.checkRecapTime()}><Icon name="refresh" size={16}/>{t('Повторить')}</button>}
      </div>
    </article>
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
  const canPlay = (item: RankedSong) => item.availableMetadata && store.isPlayable(item.song)
  const playTrack = (item: RankedSong) => void store.play([item.song], 0)
  const peak = data?.months.reduce<(NonNullable<typeof data>['months'][number]) | undefined>((best,item) => !best || item.count >= best.count ? item : best, undefined)
  const primaryArtist = data?.artists[0]?.[0]
  const importLabel = t(working && refresh ? 'Загружаю…' : data?.imported ? 'Обновить историю Navidrome' : 'Добавить историю Navidrome')
  const importHistory = client?.supportsListeningHistory && !offline &&
    <button className="year-source-button" aria-label={importLabel} title={importLabel} disabled={working || sharing} onClick={refreshHistory}>
      <Icon name="refresh" size={14}/><span>{importLabel}</span>
    </button>
  const sleeves = [...new Set(data?.ranked.flatMap(track => track.song.coverArt ? [track.song.coverArt] : []))].slice(0,3)

  async function shareCard() {
    if (!data || !top) return
    setExportError(false); setSharing(true)
    try {
      const art = await coverUrl(top.song.coverArt, offline ? undefined : client, 600).catch(() => undefined)
      if (!await store.hasRecapAccess()) return
      await shareYearCard({
        year, title: titleOf(top), artist: top.song.artist, range, art,
        metrics: [
          data.seconds >= 60
            ? {value: Math.floor(data.seconds/60), label: t('Минут на этом устройстве')}
            : {value: data.count, label: t('Прослушивания')},
          ...(data.artists.length ? [{value: data.artists.length, label: t('Артисты')}] : []),
        ],
      })
    } catch { setExportError(true) } finally { setSharing(false) }
  }
  return <section className="year-page" aria-busy={working} data-year-recap>
    <header className="year-heading">
      <h1>{t('Мой год в музыке')}</h1>
      <div className="year-tools">
        {top && importHistory}
        <div className="year-selector">
          <button className="icon-btn" aria-label={t('Предыдущий год')} disabled={year <= 1970} onClick={() => selectYear(year - 1)}><Icon name="chevronLeft" size={15}/></button>
          <span aria-live="polite">{year}</span>
          <button className="icon-btn" aria-label={t('Следующий год')} disabled={year >= seasonYear} onClick={() => selectYear(year + 1)}><Icon name="chevronRight" size={15}/></button>
        </div>
      </div>
    </header>
    {error && <p className="year-feedback" role="alert">{t('Не удалось прочитать историю прослушиваний.')} <button className="btn" disabled={working || sharing} onClick={refreshHistory}>{t('Повторить')}</button></p>}
    {data?.unavailable && <p className="year-feedback" role="status">{t('История Navidrome недоступна. Для импорта нужен Navidrome 0.64 или новее.')}</p>}
    {data?.historyError && <p className="year-feedback" role="status">{t('Не все прослушивания удалось сохранить на устройстве.')}</p>}
    {!data && working && <p role="status">{t('Загружаю…')}</p>}
    {data && !top && <article className="year-artwork year-message year-empty">
      <div className="year-message-copy">
        <span className="year-kicker">{year}</span>
        <h2>{t('Здесь появится твой трек года')}</h2>
        <p>{t('Продолжай слушать музыку в Nocturne. Итоги собираются из сохранённых прослушиваний за выбранный год.')}</p>
        {data.seconds >= 60 && <p>{t('Минут на этом устройстве: {n}', {n: Math.floor(data.seconds/60)})}</p>}
        {importHistory}
      </div>
    </article>}
    {data && top && <>
      <nav className="year-tabs" aria-label={t('Итоги года')}>{sections.map((label,i) => <button key={label} aria-current={page === i ? 'step' : undefined}
        aria-label={t(label)} onClick={() => setPage(i)}>
        <span aria-hidden="true">{i+1}/3</span>{t(label)}
      </button>)}</nav>

      {page === 0 && <>
        <article className="year-artwork year-hero">
          {top.song.coverArt && <div className="year-featured-sleeve" aria-hidden="true"><Cover id={top.song.coverArt} size={320} fluid imageOnly rounded=""/></div>}
          <div className="year-hero-text">
            <p className="year-kicker">{t('Трек года')}</p>
            <h2>{titleOf(top)}</h2>
            {top.song.artist && <p className="year-artist">{top.song.artist}</p>}
            <div className="year-actions">
              <button className="year-action year-primary" disabled={!canPlay(top)} onClick={() => playTrack(top)}><Icon name="play" size={16}/>{t('Слушать')}</button>
              <span className="year-play-count">{t('Прослушиваний: {n}', {n:top.count.toLocaleString(locale)})}</span>
            </div>
          </div>
        </article>
        <dl className="year-statline">
          {primaryArtist && <div><dt>{t('Исполнитель года')}</dt><dd>{primaryArtist}</dd></div>}
          <div><dt>{t('Дней с музыкой')}</dt><dd>{data.days.toLocaleString(locale)}</dd></div>
          <div><dt>{t('Прослушивания')}</dt><dd>{data.count.toLocaleString(locale)}</dd></div>
          {data.seconds > 0 && <div><dt>{t('Минут на этом устройстве')}</dt><dd>{data.seconds < 60 ? '<1' : Math.floor(data.seconds / 60).toLocaleString(locale)}</dd></div>}
        </dl>
      </>}

      {page === 1 && peak && <>
        <article className="year-activity">
          <div className="year-peak">
            <p className="year-kicker">{t('Самый активный месяц')}</p><h2>{monthName(peak.month)}</h2>
            <p className="year-peak-value">{t('Прослушиваний: {n}',{n:peak.count.toLocaleString(locale)})}</p>
          </div>
          <div className="year-chart" role="img" aria-label={data.months.map(item => monthName(item.month) + ' · ' + item.count).join(', ')}>
            {Array.from({length:12}, (_,index) => {
              const month = data.months.find(item => item.month === index)
              return <div key={index} aria-hidden="true" className={index === peak.month ? 'year-chart-peak' : undefined}>
                <div className="year-chart-lane"><i style={{height: (month ? (month.count / peak.count * 100) : 0) + '%'}}/></div>
                <span>{new Date(year,index,1).toLocaleDateString(locale,{month:'short'}).replace(/\.$/u,'')}</span>
              </div>
            })}
          </div>
        </article>
        <ul className="year-months">{data.months.map(item => <li key={item.month}>
          <div className="year-month-label">
            <span className="year-number">{String(item.month+1).padStart(2,'0')}</span>
            <h3>{monthName(item.month)}</h3>
          </div>
          <div className="year-month-song">
            <Cover id={item.top.song.coverArt} size={40} rounded="year-cover"/>
            <div><strong>{titleOf(item.top)}</strong>{item.top.song.artist && <small>{item.top.song.artist}</small>}</div>
          </div>
          {item.artist && <div className="year-month-artist"><small>{t('Исполнитель месяца')}</small><span>{item.artist}</span></div>}
          <span className="year-song-count" title={t('Прослушиваний: {n}',{n:item.count})}>{item.count}×</span>
          <button className="year-play" disabled={!canPlay(item.top)} aria-label={t('Слушать {name}',{name:titleOf(item.top)})} onClick={() => playTrack(item.top)}><Icon name="play" size={13}/></button>
        </li>)}</ul>
      </>}

      {page === 2 && <>
        <article className="year-artwork year-playlist-cover">
          {sleeves.length > 0 && <div className="year-sleeves" aria-hidden="true">
            {sleeves.map(id => <div key={id}><Cover id={id} size={240} fluid imageOnly rounded=""/></div>)}
          </div>}
          <div className="year-playlist-copy"><p className="year-kicker">{t('Плейлист года')}</p>
            <h2>{t('Мой {year}', {year})}</h2>
            <p className="year-track-total">{t('Треков: {n}',{n:data.ranked.length})}</p>
            <div className="year-actions">
              <button className="year-action year-primary" disabled={!playable.length} onClick={() => void store.play(playable,0,false)}><Icon name="play" size={15}/>{t('Слушать')}</button>
              <button className="year-action" disabled={working || !available.length} onClick={() => store.saveYearPlaylist(year,available.map(item => item.song))}><Icon name="playlistAdd" size={16}/>{t(saved ? 'Открыть плейлист' : 'Сохранить плейлист')}</button>
              <button className="year-action" disabled={working || sharing} onClick={() => void shareCard()}><Icon name="download" size={15}/>{t('Поделиться карточкой')}</button>
            </div>
          </div>
        </article>
        {exportError && <p role="alert">{t('Не удалось сохранить карточку.')}</p>}
        {available.length !== data.ranked.length && <p className="year-feedback">{t('В плейлист войдут треки, доступные в медиатеке.')}</p>}
        <ol className="year-list">{data.ranked.slice(0,visibleTracks).map((item,i) => <li key={item.song.id}>
          <span className="year-number">{String(i+1).padStart(2,'0')}</span><Cover id={item.song.coverArt} size={44} rounded="year-cover"/>
          <div className="year-song"><strong>{titleOf(item)}</strong>{item.song.artist && <small>{item.song.artist}</small>}</div>
          <span className="year-song-count" title={t('Прослушиваний: {n}',{n:item.count})}>{item.count}×</span>
          <button className="year-play" aria-label={t('Слушать {name}', {name:titleOf(item)})} disabled={!canPlay(item)} onClick={() => playTrack(item)}><Icon name="play" size={13}/></button>
        </li>)}</ol>
        {data.ranked.length > visibleTracks && <button className="btn justify-self-start" onClick={() => setVisibleTracks(n => n + 50)}>{t('Показать ещё')}</button>}
      </>}
      <footer className="year-source">{range && <p>{t(data.imported ? 'Устройство и Navidrome' : 'На этом устройстве')} · {range}</p>}</footer>
    </>}
    {error && !data && !working && importHistory}
  </section>
}
