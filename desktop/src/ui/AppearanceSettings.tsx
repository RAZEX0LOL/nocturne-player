import type { CSSProperties, ReactNode } from 'react'
import { PLAYER_BUTTONS, SHELVES, store, useStore, type AccentMode, type PlayerButton, type Settings, type ShelfId } from '../state/store'
import { isMac } from '../native'
import { ACCENT_SWATCHES, accentModes } from '../theme'
import { accentPresets, isAccentPreset, personalStyle, surfacePalettes, type SurfacePalette } from '../core/colors'
import { Cover } from './Cover'
import { Icon } from './Icon'
import { Slider } from './Slider'
import { t } from '../i18n'

/** Сегментный переключатель — как SegmentedControl в WinUI и NSSegmentedControl на Mac. */
function Segmented<T extends string | number>({
  value,
  options,
  onChange,
  label,
}: {
  value: T
  options: Array<{ value: T; label: string }>
  onChange: (value: T) => void
  label: string
}) {
  return (
    <div className="segmented" role="radiogroup" aria-label={label}>
      {options.map(option => (
        <label key={option.value} className="segment">
          <input type="radio" name={label} value={option.value} checked={option.value === value}
            onChange={() => onChange(option.value)} className="sr-only" />
          {option.label}
        </label>
      ))}
    </div>
  )
}

function Row({ title, description, children }: { title: string; description?: string; children: ReactNode }) {
  return (
    <div className="card settings-card flex-wrap">
      <div className="min-w-0 flex-1">
        <div>{title}</div>
        {description && <div className="text-xs text-secondary">{description}</div>}
      </div>
      {children}
    </div>
  )
}

const THEMES = { system: 'Как в системе', dark: 'Тёмная', black: 'OLED-чёрная', light: 'Светлая' } as const
const PALETTE_LABELS: Record<SurfacePalette, string> = { original: 'Оригинальная', midnight: 'Полночь', grove: 'Хвоя', plum: 'Слива' }

function StylePreview({ settings, player = false }: { settings: Settings; player?: boolean }) {
  const { queue, recent, local, lyrics } = useStore()
  const song = queue?.current?.song ?? local[0]
  const album = recent[0]
  const cover = song?.coverArt ?? album?.coverArt
  const title = song?.title ?? album?.name ?? 'Nocturne Player'
  const artist = song?.artist ?? album?.artist
  const previewLabel = t(player ? 'Предпросмотр плеера' : 'Предпросмотр стиля')
  const sleeve = player && settings.playerArtwork === 'cover'
  const firstLine = lyrics?.songID === song?.id ? lyrics?.lines.find(line => line.value.trim())?.value : undefined
  return <figure className="style-preview" aria-label={previewLabel}>
    <div className={sleeve ? "preview-sleeve" : "preview-record"} aria-hidden="true">
      {cover ? <Cover id={cover} size={112} rounded={sleeve ? "" : "rounded-full"} /> : <Icon name="album" size={32} />}
    </div>
    <figcaption className="preview-copy">
      <span className="studio-caption">{previewLabel}</span>
      <strong>{title}</strong>
      {player
        ? <span className="preview-lyrics" style={{ fontSize: `${settings.lyricsScale}em`, textAlign: settings.lyricsAlign }}>{firstLine || t('Образец текста песни')}</span>
        : artist && <span className="preview-artist">{artist}</span>}
      <span className="preview-timeline" aria-hidden="true"><i /></span>
    </figcaption>
    {!player && <div className="preview-style"><span>{t(PALETTE_LABELS[settings.surfacePalette])}</span><span>{t(ACCENT_LABELS[settings.accent])}</span></div>}
  </figure>
}

function ThemeChoices({ settings }: { settings: Settings }) {
  return <section className="settings-group">
    <h2>{t('Тема')}</h2>
    <div className="theme-choices" role="radiogroup" aria-label={t('Тема')}>
      {(Object.entries(THEMES) as [Settings['theme'],string][]).map(([id,label]) => <label key={id} className="theme-tile">
        <input type="radio" name="theme-mode" className="sr-only" checked={settings.theme === id} onChange={() => store.update({ theme: id })} />
        <i className={`mode-swatch mode-${id}`} aria-hidden="true" /><span>{t(label)}</span>
      </label>)}
    </div>
  </section>
}

function PaletteChoices({ settings }: { settings: Settings }) {
  return <section className="settings-group">
    <h2>{t('Палитра интерфейса')}</h2>
    <div className="surface-choices" role="radiogroup" aria-label={t('Палитра интерфейса')}>
      {(Object.keys(surfacePalettes) as SurfacePalette[]).map(id => {
        const { dark, light } = surfacePalettes[id]
        return <label key={id} className="surface-choice">
          <input type="radio" name="surface" className="sr-only" checked={settings.surfacePalette === id} onChange={() => store.update({ surfacePalette: id })} />
          <span className="surface-paint" aria-hidden="true">
            {dark.slice(0,3).map((tone,i) => <i key={tone} style={{'--sample-dark':tone,'--sample-light':light[i]} as CSSProperties} />)}
          </span>
          <span className="surface-name">{t(PALETTE_LABELS[id])}<i aria-hidden="true">{settings.surfacePalette === id && <Icon name="check" size={12}/>}</i></span>
        </label>
      })}
    </div>
  </section>
}

function PersonalStyleCard({ settings }: { settings: Settings }) {
  const style = personalStyle(settings)
  const saved = settings.savedStyle
  const active = saved && Object.keys(style).every(key => style[key as keyof typeof style] === saved[key as keyof typeof style])
  return <section className="settings-group">
    <h2>{t('Личный стиль')}</h2>
    <div className="style-bookmark card">
      <div className="min-w-0">
        <div className="saved-style-title" aria-live="polite">{saved ? [t(PALETTE_LABELS[saved.surfacePalette]), t(ACCENT_LABELS[saved.accent])].join(' · ') : t('Мой стиль')}</div>
        <div className="text-secondary">{saved ? [t(THEMES[saved.theme]), saved.highContrast ? t('Повышенный контраст') : undefined].filter(Boolean).join(' · ') : t('Сохраните тему, палитру, акцент, углы и контраст.')}</div>
      </div>
      <div className="bookmark-actions">
        <button className="btn" disabled={active} onClick={() => store.update({ savedStyle: style })}>{t('Сохранить стиль')}</button>
        <button className="btn btn-accent" disabled={!saved || active} onClick={() => saved && store.update(personalStyle(saved))}>{t('Применить стиль')}</button>
      </div>
    </div>
  </section>
}

const SHELF_LABELS: Record<ShelfId, string> = {
  played: 'Недавно слушал',
  recent: 'Недавно добавленные',
  starred: 'Любимые треки',
  frequent: 'Часто слушаю',
  random: 'Случайные альбомы',
}

const SECTION_LABELS: Array<{ kind: string; label: string }> = [
  { kind: 'search', label: 'Поиск' },
  { kind: 'local', label: 'На компьютере' },
  { kind: 'downloads', label: 'Загрузки' },
  { kind: 'albums', label: 'Альбомы' },
  { kind: 'artists', label: 'Артисты' },
  { kind: 'playlists', label: 'Плейлисты' },
  { kind: 'favorites', label: 'Избранное' },
  { kind: 'genres', label: 'Жанры' },
  { kind: 'radio', label: 'Радио' },
]

/** Полки главной: включить, выключить и поменять местами — порядок на главной тот же, что здесь. */
function HomeShelves({ settings }: { settings: Settings }) {
  const shown = settings.homeShelves
  const all = [...shown, ...SHELVES.filter((id) => !shown.includes(id))]
  const move = (id: ShelfId, by: -1 | 1) => {
    const order = [...shown]
    const index = order.indexOf(id)
    const target = index + by
    if (index < 0 || target < 0 || target >= order.length) return
    ;[order[index], order[target]] = [order[target]!, order[index]!]
    store.update({ homeShelves: order })
  }
  return (
    <div className="card divide-y divide-[var(--stroke)]">
      {all.map((id) => {
        const visible = shown.includes(id)
        const index = shown.indexOf(id)
        return (
          <div key={id} className="flex items-center gap-3 px-4 py-2" data-shelf={id}>
            <input
              type="checkbox"
              className="toggle"
              checked={visible}
              onChange={(event) =>
                store.update({ homeShelves: event.target.checked ? [...shown, id] : shown.filter((one) => one !== id) })
              }
              aria-label={t(SHELF_LABELS[id])}
            />
            <span className={`flex-1 ${visible ? '' : 'text-secondary'}`}>{t(SHELF_LABELS[id])}</span>
            <button className="icon-btn h-8 w-8" disabled={!visible || index === 0} onClick={() => move(id, -1)} aria-label={t('Выше')} title={t('Выше')}>
              <Icon name="chevronDown" size={12} className="rotate-180" />
            </button>
            <button
              className="icon-btn h-8 w-8"
              disabled={!visible || index === shown.length - 1}
              onClick={() => move(id, 1)}
              aria-label={t('Ниже')}
              title={t('Ниже')}
            >
              <Icon name="chevronDown" size={12} />
            </button>
          </div>
        )
      })}
    </div>
  )
}

const PLAYER_BUTTON_LABELS: Record<PlayerButton, string> = {
  speed: 'Скорость',
  sleep: 'Таймер сна',
  mini: 'Мини-плеер',
  lyrics: 'Текст песни',
  queue: 'Очередь',
}

const ACCENT_LABELS: Record<AccentMode, string> = { system: 'Системный', cover: 'Из обложки', brand: 'Классический фиолетовый', indigo: 'Индиго', cobalt: 'Кобальт', iris: 'Ирис', lagoon: 'Лагуна', glacier: 'Ледник', orchid: 'Орхидея', raspberry: 'Малина', custom: 'Свой' }

export function AppearanceSettings({ section }: { section: 'appearance' | 'player' | 'library' }) {
  const { settings } = useStore()
  return (
    <div className="studio-sections">
      {section === 'appearance' && <>
      <StylePreview settings={settings} />
      <ThemeChoices settings={settings} />
      <PaletteChoices settings={settings} />
      <section className="space-y-1">
        <h2 className="px-1 pb-1 text-sm font-semibold">{t('Цвет акцента')}</h2>
        <div className="card accent-browser">
          <div className="accent-choices" role="radiogroup" aria-label={t('Цвет акцента')}>
            {accentModes.map((mode) => (
              <label key={mode} className="accent-choice">
                <input type="radio" name="accent" value={mode} checked={settings.accent === mode}
                  onChange={() => store.update({ accent: mode })} />
                {isAccentPreset(mode) && (
                  <span className="accent-dot" style={{ '--dot-dark': accentPresets[mode].dark, '--dot-light': accentPresets[mode].light } as CSSProperties} aria-hidden="true" />
                )}
                <span>{t(ACCENT_LABELS[mode])}</span>
              </label>
            ))}
          </div>
        </div>
        {settings.accent === 'custom' && (
          <Row title={t('Свой цвет')}>
            <div className="flex flex-wrap items-center gap-2">
              {ACCENT_SWATCHES.map((color) => (
                <button
                  key={color}
                  onClick={() => store.update({ accentColor: color })}
                  className={`swatch ${settings.accentColor === color ? 'is-active' : ''}`}
                  style={{ background: color }}
                  aria-label={color}
                  title={color}
                />
              ))}
              <label className="swatch swatch-picker" title={t('Любой цвет')}>
                <input type="color" value={settings.accentColor} onChange={(event) => store.update({ accentColor: event.target.value })} aria-label={t('Любой цвет')} />
              </label>
            </div>
          </Row>
        )}
      </section>

      <section className="space-y-1">
        <h2 className="px-1 pb-1 text-sm font-semibold">{t('Форма')}</h2>
        <Row title={t('Углы')} description={t('Окна, карточки, кнопки и обложки.')}>
          <Segmented
            label={t('Углы')}
            value={settings.corners}
            options={[
              { value: 'sharp', label: t('Острые') },
              { value: 'normal', label: t('Как в системе') },
              { value: 'round', label: t('Круглые') },
            ]}
            onChange={(corners) => store.update({ corners })}
          />
        </Row>
        {isMac && (
          <Row title={t('Шрифт')}>
            <Segmented
              label={t('Шрифт')}
              value={settings.fontStyle}
              options={[
                { value: 'system', label: t('Системный') },
                { value: 'rounded', label: t('Скруглённый') },
              ]}
              onChange={(fontStyle) => store.update({ fontStyle })}
            />
          </Row>
        )}
        <Row title={t('Масштаб интерфейса')} description={t('Всё приложение крупнее или мельче, как масштаб в системе.')}>
          <Segmented
            label={t('Масштаб интерфейса')}
            value={settings.uiScale}
            options={[
              { value: 0.9, label: '90%' },
              { value: 1, label: '100%' },
              { value: 1.1, label: '110%' },
              { value: 1.25, label: '125%' },
            ]}
            onChange={(uiScale) => store.update({ uiScale })}
          />
        </Row>
        <Row title={t('Повышенный контраст')} description={t('Более чёткие границы и подписи.')}>
          <input className="toggle" type="checkbox" checked={settings.highContrast} aria-label={t('Повышенный контраст')} onChange={event => store.update({highContrast:event.target.checked})} />
        </Row>
      </section>
      <PersonalStyleCard settings={settings}/>
      </>}
      {section === 'player' && <>
      <StylePreview settings={settings} player />
      <section className="space-y-1">
        <h2 className="px-1 pb-1 text-sm font-semibold">{t('Полноэкранный плеер')}</h2>
        <Row title={t('Вид плеера')}>
          <Segmented label={t('Вид плеера')} value={settings.playerArtwork}
            options={[{ value: 'record', label: t('Пластинка') },{ value: 'cover', label: t('Обложка') }]}
            onChange={playerArtwork => store.update({playerArtwork})} />
        </Row>
        <Row title={t('Фон')}>
          <Segmented
            label={t('Фон')}
            value={settings.playerBackground}
            options={[
              { value: 'living', label: t('Живой') },
              { value: 'blur', label: t('Размытая обложка') },
              { value: 'solid', label: t('Однотонный') },
            ]}
            onChange={(playerBackground) => store.update({ playerBackground })}
          />
        </Row>
        <Row title={t('Визуализатор')}>
          <Segmented
            label={t('Визуализатор')}
            value={settings.visualizer ? settings.visualizerStyle : 'off'}
            options={[
              { value: 'bars', label: t('Полосы') },
              { value: 'wave', label: t('Волна') },
              { value: 'off', label: t('Нет') },
            ]}
            onChange={(value) =>
              store.update(value === 'off' ? { visualizer: false } : { visualizer: true, visualizerStyle: value })
            }
          />
        </Row>
      </section>

      <section className="space-y-1">
        <h2 className="px-1 pb-1 text-sm font-semibold">{t('Текст песни')}</h2>
        <Row title={t('Размер')}>
          <Segmented
            label={t('Размер текста песни')}
            value={settings.lyricsScale}
            options={[
              { value: 0.85, label: t('Мелкий') },
              { value: 1, label: t('Обычный') },
              { value: 1.2, label: t('Крупный') },
              { value: 1.45, label: t('Огромный') },
            ]}
            onChange={(lyricsScale) => store.update({ lyricsScale })}
          />
        </Row>
        <Row title={t('Выравнивание')}>
          <Segmented
            label={t('Выравнивание текста песни')}
            value={settings.lyricsAlign}
            options={[
              { value: 'left', label: t('По левому краю') },
              { value: 'center', label: t('По центру') },
            ]}
            onChange={(lyricsAlign) => store.update({ lyricsAlign })}
          />
        </Row>
      </section>



      <section className="space-y-1">
        <h2 className="px-1 pb-1 text-sm font-semibold">{t('Панель плеера')}</h2>
        <div className="card grid grid-cols-1 gap-x-6 px-4 py-2 sm:grid-cols-2 lg:grid-cols-3">
          {PLAYER_BUTTONS.map((button) => {
            const hidden = settings.hiddenPlayerButtons.includes(button)
            return (
              <label key={button} className="flex items-center gap-3 py-2" data-player-button={button}>
                <input
                  type="checkbox"
                  className="toggle"
                  checked={!hidden}
                  onChange={(event) =>
                    store.update({
                      hiddenPlayerButtons: event.target.checked
                        ? settings.hiddenPlayerButtons.filter((one) => one !== button)
                        : [...settings.hiddenPlayerButtons, button],
                    })
                  }
                  aria-label={t(PLAYER_BUTTON_LABELS[button])}
                />
                <span className={hidden ? 'text-secondary' : ''}>{t(PLAYER_BUTTON_LABELS[button])}</span>
              </label>
            )
          })}
        </div>
      </section>

      </>}
      {section === 'library' && <>
      <section className="space-y-1">
        <h2 className="px-1 pb-1 text-sm font-semibold">{t('Размеры')}</h2>
        <Row title={t('Плотность списков')}>
          <Segmented
            label={t('Плотность списков')}
            value={settings.density}
            options={[
              { value: 'comfortable', label: t('Обычная') },
              { value: 'compact', label: t('Компактная') },
            ]}
            onChange={(density) => store.update({ density })}
          />
        </Row>
        <Row title={t('Размер обложек')} description={t('В сетках альбомов и на полках главной.')}>
          <span className="w-12 text-right text-sm tabular-nums text-secondary">{settings.cardSize}</span>
          <Slider value={settings.cardSize} min={128} max={256} step={8} onChange={(cardSize) => store.update({ cardSize })} label={t('Размер обложек')} className="w-48" />
        </Row>
      </section>

      <section className="space-y-1">
        <h2 className="px-1 pb-1 text-sm font-semibold">{t('Главная')}</h2>
        <HomeShelves settings={settings} />
      </section>

      <section className="space-y-1">
        <h2 className="px-1 pb-1 text-sm font-semibold">{t('Разделы медиатеки')}</h2>
        <div className="card grid grid-cols-1 gap-x-6 px-4 py-2 sm:grid-cols-2 lg:grid-cols-3">
          {SECTION_LABELS.map(({ kind, label }) => {
            const hidden = settings.hiddenSections.includes(kind)
            return (
              <label key={kind} className="flex items-center gap-3 py-2">
                <input
                  type="checkbox"
                  className="toggle"
                  checked={!hidden}
                  onChange={(event) =>
                    store.update({
                      hiddenSections: event.target.checked
                        ? settings.hiddenSections.filter((one) => one !== kind)
                        : [...settings.hiddenSections, kind],
                    })
                  }
                  aria-label={t(label)}
                />
                <span className={hidden ? 'text-secondary' : ''}>{t(label)}</span>
              </label>
            )
          })}
        </div>
      </section>
      </>}
    </div>
  )
}
