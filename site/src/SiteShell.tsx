import { useEffect, useRef, useState } from 'react'
import { LanguageSwitch } from './LanguageSwitch'
import { Logo } from './Logo'
import { language, localizePath, t } from './i18n'

type Page = 'home' | 'start' | 'support' | 'privacy'

function Wordmark() {
  return (
    <a className="wordmark" href={localizePath('/')} aria-label="Nocturne Player">
      <Logo size={29} />
      <span>
        Nocturne <b>Player</b>
      </span>
    </a>
  )
}

export function SiteHeader({ page }: { page: Page }) {
  const [open, setOpen] = useState(false)
  const header = useRef<HTMLElement>(null)
  const toggle = useRef<HTMLButtonElement>(null)
  useEffect(() => {
    if (!open) return
    header.current?.querySelector<HTMLAnchorElement>('.mast-nav a')?.focus()
    const closeOutside = (event: PointerEvent) => {
      if (!header.current?.contains(event.target as Node)) setOpen(false)
    }
    const escape = (event: KeyboardEvent) => {
      if (event.key === 'Escape') {
        setOpen(false)
        toggle.current?.focus()
      }
    }
    document.addEventListener('pointerdown', closeOutside)
    document.addEventListener('keydown', escape)
    return () => {
      document.removeEventListener('pointerdown', closeOutside)
      document.removeEventListener('keydown', escape)
    }
  }, [open])
  return (
    <header
      className="site-bar"
      ref={header}
      onBlur={(event) => {
        if (!event.currentTarget.contains(event.relatedTarget)) setOpen(false)
      }}
    >
      <a className="skip" href="#main">
        {language === 'en' ? 'Skip to content' : 'К содержимому'}
      </a>
      <div className="wrap mast-inner">
        <Wordmark />
        <nav
          id="main-navigation"
          className={'mast-nav' + (open ? ' is-open' : '')}
          aria-label={language === 'en' ? 'Main navigation' : 'Основная навигация'}
          onClick={() => setOpen(false)}
        >
          {(
            [
              ['home', '/', 'Плеер'],
              ['start', '/start', 'С чего начать'],
              ['support', '/support', 'Поддержка'],
            ] as const
          ).map(([id, path, label]) => (
            <a key={id} href={localizePath(path)} aria-current={page === id ? 'page' : undefined}>
              {t(label)}
            </a>
          ))}
          <a href={page === 'home' ? '#changelog' : localizePath('/#changelog')}>{t('Что нового')}</a>
        </nav>
        <div className="mast-actions">
          <LanguageSwitch />
          <a className="mast-download" href={page === 'home' ? '#download' : localizePath('/#download')}>
            {t('Скачать')}
          </a>
          <button
            type="button"
            className="menu-toggle"
            ref={toggle}
            aria-expanded={open}
            aria-controls="main-navigation"
            aria-label={language === 'en' ? 'Navigation menu' : 'Меню навигации'}
            onClick={() => setOpen(!open)}
          >
            <svg
              width="22"
              height="22"
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              strokeWidth="1.8"
              aria-hidden="true"
            >
              <path d={open ? 'm6 6 12 12M18 6 6 18' : 'M3 7h18M3 12h18M3 17h18'} />
            </svg>
          </button>
        </div>
      </div>
    </header>
  )
}

export function SiteFooter() {
  return (
    <footer className="site-footer">
      <div className="wrap footer-inner">
        <Wordmark />
        <nav aria-label={language === 'en' ? 'Footer' : 'Нижняя навигация'}>
          <a href={localizePath('/#screens')}>{t('Скриншоты')}</a>
          <a href={localizePath('/#download')}>{t('Скачать')}</a>
          <a href={localizePath('/start')}>{t('С чего начать')}</a>
          <a href={localizePath('/support')}>{t('Поддержка')}</a>
          <a href={localizePath('/privacy')}>{t('Конфиденциальность')}</a>
          <a href="https://github.com/RAZEX0LOL/nocturne-player">GitHub</a>
        </nav>
      </div>
    </footer>
  )
}
