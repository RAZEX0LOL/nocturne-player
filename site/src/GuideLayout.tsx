import { useEffect, useRef, useState, type ReactNode } from 'react'
import { SiteFooter, SiteHeader } from './SiteShell'
import { language } from './i18n'
import './guide.css'

export function words(ru: string, en: string) {
  return language === 'ru' ? ru : en
}

export type GuideSection = {
  id: string
  title: string
  linkTitle?: string
  body: ReactNode
}

type GuideProps = {
  page: 'start' | 'support' | 'privacy'
  title: string
  lead: string
  meta?: ReactNode
  action?: ReactNode
  sections: GuideSection[]
}

export function GuideLayout({ page, title, lead, meta, action, sections }: GuideProps) {
  const article = useRef<HTMLDivElement>(null)
  const [active, setActive] = useState(sections[0].id)
  const contents = words('На этой странице', 'On this page')

  useEffect(() => {
    const targets = Array.from(article.current?.querySelectorAll<HTMLElement>('.guide-section') ?? [])
    const fragment = targets.find((section) => '#' + section.id === location.hash)
    fragment?.scrollIntoView({ behavior: 'instant' })

    let frame = 0
    function update() {
      const readingLine = Math.min(window.innerHeight * 0.32, 220)
      const last = targets.at(-1)
      // Короткий последний раздел часто полностью виден раньше, чем его заголовок дойдёт до шапки.
      const current = last && last.getBoundingClientRect().bottom <= window.innerHeight
        ? last : targets.filter((section) => section.getBoundingClientRect().top <= readingLine).at(-1)
      setActive(current?.id ?? targets[0]?.id ?? '')
      frame = 0
    }
    function schedule() {
      if (!frame) frame = requestAnimationFrame(update)
    }
    update()
    window.addEventListener('scroll', schedule, { passive: true })
    window.addEventListener('resize', schedule)
    return () => {
      cancelAnimationFrame(frame)
      window.removeEventListener('scroll', schedule)
      window.removeEventListener('resize', schedule)
    }
  }, [])

  const links = (
    <ul className="guide-links">
      {sections.map(({ id, title, linkTitle }) => (
        <li key={id}><a href={'#' + id} aria-current={active === id ? 'location' : undefined}
          onClick={(event) => event.currentTarget.closest('details')?.removeAttribute('open')}>
          {linkTitle ?? title}
        </a></li>
      ))}
    </ul>
  )
  return <>
    <SiteHeader page={page} />
    <main id="main" className={'guide guide-' + page}>
      <div className="guide-hero">
        <h1>{title}</h1>
        <div className="guide-intro">
          <p>{lead}</p>
          {meta && <p className="guide-meta">{meta}</p>}
          {action && <div className="guide-actions">{action}</div>}
        </div>
      </div>
      <div className="guide-grid">
        <aside className="guide-index">
          <nav aria-label={contents} className="guide-desktop-index">
            <h2>{contents}</h2>
            {links}
          </nav>
          <details className="guide-mobile-index">
            <summary>{contents}</summary>
            <nav aria-label={contents}>{links}</nav>
          </details>
        </aside>
        <div className="guide-article" ref={article}>
          {sections.map(({ id, title, body }) => (
            <section id={id} key={id} className="guide-section" tabIndex={-1} aria-labelledby={id + '-title'}>
              <h2 id={id + '-title'}>{title}</h2>
              <div className="guide-copy">{body}</div>
            </section>
          ))}
        </div>
      </div>
    </main>
    <SiteFooter />
  </>
}
