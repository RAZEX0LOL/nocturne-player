import { useEffect, useState, type ReactNode } from 'react'
import {
  BASE,
  BUILT_VERSION,
  PLATFORMS,
  detectPlatform,
  downloadUrl,
  loadRelease,
  megabytes,
  type ChangelogEntry,
  type Platform,
  type PlatformId,
  type ReleaseInfo,
} from './downloads'
import bundledChangelog from '../changelog.json'
import { SiteHeader, SiteFooter } from './SiteShell'
import { RecordPreview } from './RecordPreview'
import { language, localizePath, t } from './i18n'
import './home.css'

const copy = (ru: string, en: string) => (language === 'ru' ? ru : en)

function Section({ id, title, lead, children }: { id: string; title: string; lead?: string; children: ReactNode }) {
  return (
    <section id={id} className="home-section wrap">
      <header className="section-lead">
        <h2>{title}</h2>
        {lead && <p>{lead}</p>}
      </header>
      {children}
    </section>
  )
}

function Hero({ main }: { main?: Platform }) {
  const action =
    main?.id === 'mac'
      ? copy('Скачать для Mac', 'Download for Mac')
      : main?.id === 'ios'
        ? t('Скачать в App Store')
        : main
          ? t('Скачать для {name}', { name: main.name })
          : t('Скачать')
  const target =
    main?.id === 'mac' || main?.id === 'linux' ? '#download-' + main.id : (main && downloadUrl(main)) || '#download'
  return (
    <section className="hero wrap" id="top">
      <div className="hero-copy">
        <p className="protocol">
          <span aria-hidden="true">⌁</span> Navidrome / Subsonic
        </p>
        <h1>
          Nocturne <span>Player</span>
        </h1>
        <p className="hero-description">
          {copy(
            'Плеер для своей музыки. Подключи Navidrome или открой файлы с устройства. Слушай дома, бери альбомы в дорогу.',
            'A player for your own music. Connect to Navidrome or open files from your device. Listen at home and take your albums offline.',
          )}
        </p>
        <div className="hero-actions">
          <a className="primary-link" href={target}>
            {action}
          </a>
          <a className="secondary-link" href={main ? '#download' : '#screens'}>
            {main ? t('Все платформы') : t('Скриншоты')}
          </a>
        </div>
        <p className="hero-note">{copy('Бесплатно. Без рекламы и подписок.', 'Free. No ads or subscriptions.')}</p>
      </div>
      <RecordPreview />
    </section>
  )
}

const translated = (pair: readonly [string, string]) => copy(pair[0], pair[1])

const displays = [
  {
    id: 'desktop',
    file: 'desktop-library',
    tab: ['Компьютер', 'Desktop'],
    title: ['Плейлист на большом экране', 'A playlist on the big screen'],
    detail: [
      'Названия треков, исполнители, альбомы и оценки собраны в таблице. Выбирай музыку с помощью мыши и клавиатуры.',
      'Browse tracks, artists, albums and ratings in a single table with your mouse and keyboard.',
    ],
    alt: [
      'Светлая тема на компьютере: плейлист с таблицей треков, оценками и длительностью',
      'A desktop playlist in the light theme, showing tracks, ratings and running times',
    ],
    size: [1440, 900],
  },
  {
    id: 'iphone',
    file: 'listening-iphone',
    tab: ['iPhone', 'iPhone'],
    title: ['Всё под большим пальцем', 'Playback within thumb’s reach'],
    detail: [
      'Потяни плеер вниз, чтобы свернуть. Текст песни, скорость и выбор устройства находятся в нижней панели.',
      'Swipe down to close the player. Lyrics, speed and audio output are in the bottom bar.',
    ],
    alt: [
      'Экран воспроизведения на iPhone с пластинкой и управлением',
      'iPhone playback screen with record artwork and playback controls',
    ],
    size: [640, 1389],
  },
  {
    id: 'ipad',
    file: 'listening-ipad',
    tab: ['iPad', 'iPad'],
    title: ['Трек и очередь рядом', 'The track and queue side by side'],
    detail: [
      'Разверни iPad горизонтально, чтобы видеть, что играет сейчас и какой трек будет следующим.',
      'Turn your iPad sideways to see what’s playing and what comes next.',
    ],
    alt: ['Горизонтальный плеер и очередь на iPad', 'Landscape iPad player with its queue open'],
    size: [1440, 1001],
  },
  {
    id: 'android',
    file: 'android-lyrics-room',
    tab: ['Android', 'Android'],
    title: ['Текст песни в такт музыке', 'Lyrics in time with the music'],
    detail: [
      'Текущая строка выделяется во время воспроизведения. Коснись другой строки, чтобы перейти к этому месту в песне.',
      'The current line is highlighted during playback. Tap another line to jump to that point in the song.',
    ],
    alt: ['Синхронный текст песни на Android с выделенной текущей строкой', 'Synced lyrics on Android with the current line highlighted'],
    size: [640, 1422],
  },
] as const

function PlatformScreenshot({ screen }: { screen: (typeof displays)[number] }) {
  const [status, setStatus] = useState<'loading' | 'ready' | 'error'>('loading')
  const [attempt, setAttempt] = useState(0)
  const original = '/shots/' + screen.file + (language === 'en' ? '-en' : '') + '.webp'
  const source = attempt ? original + '?retry=' + attempt : original

  return (
    <div className={'screen-shot ' + screen.id}>
      <a
        className="screen-fullsize"
        href={original}
        style={{ visibility: status === 'ready' ? 'visible' : 'hidden' }}
        aria-label={copy('Открыть скриншот в полном размере', 'Open full-size screenshot')}
      >
        <img
          src={source}
          alt={translated(screen.alt)}
          width={screen.size[0]}
          height={screen.size[1]}
          onLoad={() => setStatus('ready')}
          onError={() => setStatus('error')}
        />
      </a>
      {status !== 'ready' && (
        <div className="screen-feedback">
          <p role="status">{status === 'loading'
            ? copy('Загружаем снимок…', 'Loading screenshot…')
            : copy('Не удалось загрузить снимок.', 'The screenshot could not load.')}</p>
          {status === 'error' && (
            <button type="button" className="secondary-link" onClick={() => {
              setStatus('loading')
              setAttempt(current => current + 1)
            }}>{copy('Повторить', 'Try again')}</button>
          )}
        </div>
      )}
    </div>
  )
}

function Screens({ main }: { main?: PlatformId }) {
  const [selected, setSelected] = useState(() => {
    if (main === 'android') return 3
    if (main !== 'ios') return 0
    const tablet = /iPad/.test(navigator.userAgent) || (/Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints > 1)
    return tablet ? 2 : 1
  })
  const screen = displays[selected]!
  return (
    <Section id="screens" title={copy('Плеер вблизи', 'Inside the player')}>
      <div className="device-tabs" role="tablist" aria-label={t('Платформа')}>
        {displays.map((device, i) => (
          <button
            key={device.id}
            id={'device-' + device.id}
            type="button"
            role="tab"
            aria-selected={selected === i}
            aria-controls="device-panel"
            tabIndex={selected === i ? 0 : -1}
            onClick={() => setSelected(i)}
            onKeyDown={(event) => {
              const next =
                event.key === 'Home'
                  ? 0
                  : event.key === 'End'
                    ? displays.length - 1
                    : event.key === 'ArrowRight'
                      ? (i + 1) % displays.length
                      : event.key === 'ArrowLeft'
                        ? (i + displays.length - 1) % displays.length
                        : undefined
              if (next === undefined) return
              event.preventDefault()
              setSelected(next)
              document.getElementById('device-' + displays[next]!.id)?.focus()
            }}
          >
            {translated(device.tab)}
          </button>
        ))}
      </div>
      <div className="screen-panel" id="device-panel" role="tabpanel" aria-labelledby={'device-' + screen.id}>
        <div className="screen-caption">
          <span className="screen-platform">{translated(screen.tab)}</span>
          <h3>{translated(screen.title)}</h3>
          <p>{translated(screen.detail)}</p>
        </div>
        <PlatformScreenshot key={screen.id} screen={screen} />
      </div>
    </Section>
  )
}

const features = [
  [
    'Офлайн',
    'Offline',
    'Скачивай альбомы и плейлисты или добавляй файлы прямо с устройства.',
    'Download albums and playlists or add files straight from your device.',
  ],
  [
    'Очередь',
    'Play queue',
    'Сохрани очередь на сервере и продолжи на другом устройстве с той же секунды.',
    'Save the queue on your server and pick up at the same second on another device.',
  ],
  [
    'Тексты песен',
    'Lyrics',
    'Читай синхронный текст с сервера. Для недостающих текстов можно включить поиск в LRCLIB.',
    'Follow synced lyrics from your server. Enable LRCLIB lookup for tracks with missing lyrics.',
  ],
  [
    'Звук',
    'Sound',
    'Настрой эквалайзер, выровняй громкость с ReplayGain и выбери плавный переход между треками.',
    'Adjust the EQ, balance volume with ReplayGain and set a crossfade between tracks.',
  ],
  [
    'Оформление',
    'Appearance',
    'Выбирай палитру и акцент, меняй контраст и сохраняй любимое сочетание в «Мой стиль».',
    'Choose a palette and accent, adjust contrast and save your combination in My Style.',
  ],
  [
    'Режим демо',
    'Demo mode',
    'Послушай встроенные альбомы на iPhone, iPad, Android или Mac из App Store. Для демоверсии сервер не нужен.',
    'Explore the built-in albums on iPhone, iPad, Android or the Mac App Store edition before connecting a server.',
  ],
] as const
function Features() {
  return (
    <Section id="features" title={t('Возможности')}>
      <dl className="feature-list">
        {features.map(([ru, en, body, translation]) => (
          <div key={en}>
            <dt>{copy(ru, en)}</dt>
            <dd>{copy(body, translation)}</dd>
          </div>
        ))}
      </dl>
    </Section>
  )
}

function PlatformIcon({ id }: { id: PlatformId }) {
  const paths: Record<PlatformId, ReactNode> = {
    mac: (
      <path d="M16.4 12.6c0-2.2 1.8-3.3 1.9-3.3-1-1.5-2.6-1.7-3.2-1.7-1.4-.1-2.6.8-3.3.8-.7 0-1.7-.8-2.8-.8C7.5 7.6 6 8.5 5.2 10c-1.6 2.8-.4 6.9 1.1 9.1.8 1.1 1.7 2.3 2.8 2.3 1.1 0 1.6-.7 2.9-.7 1.4 0 1.7.7 2.9.7 1.2 0 2-1.1 2.7-2.2.9-1.3 1.2-2.5 1.2-2.6 0 0-2.4-.9-2.4-3.9ZM14.2 6c.6-.8 1-1.8.9-2.9-.9 0-2 .6-2.7 1.4-.6.7-1.1 1.7-1 2.8 1 .1 2.1-.5 2.8-1.3Z" />
    ),
    ios: (
      <path d="M8 2h8a2 2 0 0 1 2 2v16a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2Zm0 2v15h8V4H8Zm4 16.2a.9.9 0 1 0 0 1.8.9.9 0 0 0 0-1.8Z" />
    ),
    windows: (
      <path d="M3 5.5 10.4 4.5v7H3v-6Zm8.4-1.2L21 3v8.5h-9.6V4.3ZM3 12.5h7.4v7L3 18.5v-6Zm8.4 0H21V21l-9.6-1.3v-7.2Z" />
    ),
    android: (
      <path d="M7 9h10v8a1 1 0 0 1-1 1h-1v3h-2v-3h-2v3H9v-3H8a1 1 0 0 1-1-1V9Zm-2.5 0h1v6h-1a1 1 0 0 1-1-1v-4a1 1 0 0 1 1-1Zm14 0h1a1 1 0 0 1 1 1v4a1 1 0 0 1-1 1h-1V9ZM8.2 4.2l.9-.5 1 1.8A5 5 0 0 1 12 5c.7 0 1.3.1 1.9.4l1-1.7.9.5-1 1.6A4.4 4.4 0 0 1 17 8H7a4.4 4.4 0 0 1 2.2-2.2l-1-1.6ZM10 6.5a.6.6 0 1 0 0 1.2.6.6 0 0 0 0-1.2Zm4 0a.6.6 0 1 0 0 1.2.6.6 0 0 0 0-1.2Z" />
    ),
    linux: (
      <path d="M12 2c2.2 0 3.4 1.9 3.4 4.4 0 1.5.6 2.7 1.6 4 1.4 1.8 2.5 3.8 2.5 5.9 0 1.1-.6 1.6-1.4 1.8-.3 1.8-1.7 3.4-3.6 3.4-1 0-1.6-.5-2.5-.5s-1.5.5-2.5.5c-1.9 0-3.3-1.6-3.6-3.4-.8-.2-1.4-.7-1.4-1.8 0-2.1 1.1-4.1 2.5-5.9 1-1.3 1.6-2.5 1.6-4C8.6 3.9 9.8 2 12 2Zm-1.5 4.2a.8.8 0 1 0 0 1.6.8.8 0 0 0 0-1.6Zm3 0a.8.8 0 1 0 0 1.6.8.8 0 0 0 0-1.6ZM12 9.2c-.8 0-1.6.4-1.6.8s.8.9 1.6.9 1.6-.5 1.6-.9-.8-.8-1.6-.8Z" />
    ),
  }
  return (
    <svg viewBox="0 0 24 24" className="h-7 w-7 fill-current" aria-hidden="true">
      {paths[id]}
    </svg>
  )
}

function Download({ main, release }: { main?: PlatformId; release: ReleaseInfo }) {
  return (
    <Section
      id="download"
      title={copy('Скачать плеер', 'Download the player')}
      lead={copy(
        `Установщики для компьютера и Android · ${release.version ?? BUILT_VERSION}. Версии для iPhone, iPad и Mac из App Store обновляются через магазин.`,
        `Desktop and Android installers · ${release.version ?? BUILT_VERSION}. App Store editions for iPhone, iPad and Mac update through the store.`,
      )}
    >
      <div className="packages">
        {PLATFORMS.map((platform) => {
          const size = release.sizes[platform.id]
          const mac = platform.id === 'mac'
          return (
            <article className="package" key={platform.id} id={'download-' + platform.id}>
              <div className="package-name">
                <PlatformIcon id={platform.id} />
                <div>
                  <h3>{t(platform.name)}</h3>
                  <p>{mac ? 'Apple Silicon · Intel' : t(platform.detail)}</p>
                </div>
              </div>
              <div className="package-note">
                {mac
                  ? copy(
                      'Для Mac с Apple Silicon можно скачать образ диска. В App Store есть версия и для Intel.',
                      'On Apple Silicon, you can download the disk image. The App Store edition also supports Intel.',
                    )
                  : t(platform.note)}
              </div>
              <div className="package-actions">
                {platform.id === main && <small>{t('Твоя система')}</small>}
                <a className="package-primary" href={downloadUrl(platform)}>
                  {t(platform.action)}
                  {size && <span> · {megabytes(size)}</span>}
                </a>
                {platform.alt && (
                  <a className="package-alt" href={platform.alt.href ?? `${BASE}/${platform.alt.file}`}>
                    {t(platform.alt.action)}
                  </a>
                )}
              </div>
            </article>
          )
        })}
      </div>
      <a className="inline-link" href="https://github.com/RAZEX0LOL/nocturne-releases/releases/tag/updates">
        {copy('Все установщики на GitHub', 'All installers on GitHub')}
      </a>
    </Section>
  )
}

const KIND_LABEL = { new: 'Новое', better: 'Лучше', fix: 'Исправлено' } as const

/** Текст записи: по-английски берём перевод, если он есть, иначе показываем оригинал. */
const text = (ru: string, en?: string) => (language === 'en' && en ? en : ru)
const PLATFORM_LABEL: Record<PlatformId, string> = {
  mac: 'Mac',
  windows: 'Windows',
  linux: 'Linux',
  android: 'Android',
  ios: 'iPhone / iPad',
}

const dateLabel = (date: string) =>
  new Date(`${date}T12:00:00`).toLocaleDateString(language === 'en' ? 'en-GB' : 'ru-RU', {
    day: 'numeric',
    month: 'long',
    year: 'numeric',
  })

/** Что нового в каждой версии: последние раскрыты, фильтр — по своей платформе. */
function Changelog({ entries, main }: { entries: ChangelogEntry[]; main?: PlatformId }) {
  const [filter, setFilter] = useState<PlatformId | 'all'>('all')
  const [all, setAll] = useState(false)
  const platforms = (['mac', 'windows', 'linux', 'android', 'ios'] as PlatformId[]).filter((id) =>
    entries.some((entry) => entry.platforms.includes(id)),
  )
  const shown = entries
    .map((entry) => ({
      ...entry,
      changes: entry.changes.filter(
        (change) => filter === 'all' || (change.platforms ?? entry.platforms).includes(filter),
      ),
    }))
    .filter((entry) => entry.changes.length)
  const visible = all ? shown : shown.slice(0, 3)
  return (
    <Section id="changelog" title={t('История версий')}>
      <div role="group" aria-label={t('Платформа')} className="release-filters">
        {(['all', ...platforms] as const).map((id) => (
          <button key={id} type="button" aria-pressed={filter === id} onClick={() => setFilter(id)}>
            {id === 'all' ? t('Все') : PLATFORM_LABEL[id]}
            {id === main && <span>{copy(' · твоя', ' · yours')}</span>}
          </button>
        ))}
      </div>
      <ol className="release-list">
        {visible.map((entry, index) => (
          <li key={entry.version} data-version={entry.version}>
            <details open={index === 0} key={filter}>
              <summary>
                <strong>{entry.version}</strong>
                <time dateTime={entry.date}>{dateLabel(entry.date)}</time>
                <span aria-hidden="true">+</span>
              </summary>
              <article>
                <h3>{text(entry.summary, entry.summary_en)}</h3>
                <p className="release-platforms">{entry.platforms.map((id) => PLATFORM_LABEL[id]).join(' · ')}</p>
                <ul>
                  {entry.changes.map((change) => (
                    <li key={change.text}>
                      <b>{t(KIND_LABEL[change.kind])}</b>
                      <div>
                        {text(change.text, change.text_en)}
                        {change.platforms && filter === 'all' && (
                          <small>{change.platforms.map((id) => PLATFORM_LABEL[id]).join(' · ')}</small>
                        )}
                      </div>
                    </li>
                  ))}
                </ul>
              </article>
            </details>
          </li>
        ))}
      </ol>
      {shown.length > visible.length && (
        <button type="button" className="secondary-link more-releases" onClick={() => setAll(true)}>
          {t('Показать все версии ({n})', { n: shown.length })}
        </button>
      )}
    </Section>
  )
}

const FAQ: Array<[string, ReactNode]> = [
  [
    'Что такое Navidrome и зачем он нужен?',
    <>
      {t(
        'Navidrome — бесплатный сервер для своей музыкальной коллекции: ставится на домашний компьютер, NAS или VPS и раздаёт музыку по сети. Nocturne Player — плеер к нему. Подойдёт и любой другой сервер с API Subsonic.',
      )}{' '}
      <a className="text-accent underline-offset-4 hover:underline" href={localizePath('/start')}>
        {t('С чего начать')}
      </a>
    </>,
  ],
  [
    'Можно без сервера?',
    copy(
      'Да. На компьютере, iPhone, iPad и Android выбери на экране входа музыку с устройства и добавь свои аудиофайлы. В версиях для iPhone, iPad, Android и Mac из App Store есть также встроенная демомедиатека.',
      'Yes. On desktop, iPhone, iPad and Android, choose local music on the welcome screen and add your audio files. The iPhone, iPad, Android and Mac App Store editions also include a demo library.',
    ),
  ],
  [
    'Как подключиться?',
    t(
      'Открой приложение, введи адрес сервера, логин и пароль Navidrome. Пароль хранится в системном хранилище — Связке ключей, Keystore или менеджере учётных данных Windows.',
    ),
  ],
  [
    'Как приходят обновления?',
    t(
      'На компьютере и Android обновления доступны в приложении: настройки, загрузки и вход сохраняются. На Android разреши установку из Nocturne Player, когда система попросит. Версии из App Store обновляются через App Store.',
    ),
  ],
  [
    'Почему Windows предупреждает при первом запуске?',
    t(
      'Версия для Windows пока не подписана сертификатом Microsoft, поэтому SmartScreen её не знает. Нажми «Подробнее» → «Выполнить в любом случае» — это нужно один раз. Версия для Mac подписана и проверена Apple, там предупреждений нет.',
    ),
  ],
  [
    'Сколько стоит?',
    t(
      'Бесплатно, без рекламы и подписок. Разработчик не собирает историю прослушиваний. О подключениях к серверу, поиске текстов и проверке обновлений — в политике конфиденциальности.',
    ),
  ],
]

function Faq() {
  return (
    <Section id="faq" title={t('Частые вопросы')}>
      <div className="questions">
        {FAQ.map(([question, answer]) => (
          <details key={question} className="group bg-panel/40 open:bg-panel/80">
            <summary className="flex cursor-pointer list-none items-center justify-between gap-4 px-6 py-5 text-left font-semibold">
              {t(question)}
              <span className="text-xl text-muted transition group-open:rotate-45" aria-hidden="true">
                +
              </span>
            </summary>
            <div className="px-6 pb-6 text-base leading-relaxed text-muted">{answer}</div>
          </details>
        ))}
      </div>
      <a className="inline-link" href={localizePath('/support')}>
        {t('Помощь с Nocturne Player')}
      </a>
    </Section>
  )
}

export function App() {
  const [release, setRelease] = useState<ReleaseInfo>({ version: BUILT_VERSION, sizes: {} })
  const [platform] = useState(detectPlatform)
  useEffect(() => {
    loadRelease().then(
      (info) => setRelease((current) => ({ ...info, version: info.version ?? current.version })),
      () => undefined,
    )
  }, [])
  const main = PLATFORMS.find((one) => one.id === platform && downloadUrl(one))
  return (
    <>
      <SiteHeader page="home" />
      <main id="main">
        <Hero main={main} />
        <Screens main={main?.id} />
        <Features />
        <Download main={main?.id} release={release} />
        <Changelog entries={release.changelog ?? (bundledChangelog.releases as ChangelogEntry[])} main={main?.id} />
        <Faq />
      </main>
      <SiteFooter />
    </>
  )
}
