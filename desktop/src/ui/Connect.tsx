import { useEffect, useRef, useState } from 'react'
import { serverTransportHint, type NavidromeClient } from '../core/client'
import { store } from '../state/store'
import { t } from '../i18n'

export function ConnectionCheck({ client }: { client: NavidromeClient }) {
  const [message, setMessage] = useState('')
  const [busy, setBusy] = useState(false)
  const check = async () => {
    setBusy(true); setMessage('')
    try { await client.ping(); setMessage(t('Navidrome доступен. Вход выполнен.')) }
    catch (error) { setMessage(error instanceof Error ? error.message : t('Не удалось связаться с сервером. Проверь сеть и адрес Navidrome.')) }
    finally { setBusy(false) }
  }
  return <div><button className="btn" disabled={busy} onClick={() => void check()}>{t(busy ? 'Подключаюсь…' : 'Проверить подключение')}</button>
    {message && <p role="status" className="text-sm text-secondary">{message}</p>}</div>
}

export function ServerForm({ onBack }: { onBack: () => void }) {
  const [server, setServer] = useState('')
  const [username, setUsername] = useState('')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string>()
  const hint = serverTransportHint(server)
  const request = useRef<AbortController | null>(null)
  useEffect(() => () => request.current?.abort(), [])

  const submit = async (event: React.FormEvent) => {
    event.preventDefault()
    if (busy) return
    const controller = new AbortController()
    request.current = controller
    setBusy(true)
    setError(undefined)
    const problem = await store.connect(server.trim(), username.trim(), password, controller.signal)
    if (!controller.signal.aborted) { setError(problem); setBusy(false) }
  }

  return (
    <form onSubmit={submit} onChange={() => {
      request.current?.abort()
      setBusy(false)
      setError(undefined)
    }} onKeyDown={event => {
      if (event.key === 'Escape') { event.stopPropagation(); onBack() }
    }} className="card flyout w-full max-w-md space-y-4 p-6" aria-labelledby="server-form-title">
      <h2 id="server-form-title" className="section-title">{t('Подключить сервер')}</h2>
      <p className="text-sm text-secondary">{t('Введите данные своего музыкального сервера Navidrome или Subsonic.')}</p>
      <label className="block space-y-1.5">
        <span className="text-sm">{t('Адрес сервера')}</span>
        <input className="field" value={server} onChange={(e) => setServer(e.target.value)} placeholder="https://music.example.com" autoComplete="url" aria-describedby={hint ? 'server-address-hint' : undefined} aria-invalid={Boolean(hint && error === hint)} autoFocus required />
      </label>
      {hint && <p id="server-address-hint" role={error === hint ? 'alert' : undefined} className={error === hint ? 'text-sm text-red-400' : 'text-sm text-secondary'}>{hint}</p>}
      <label className="block space-y-1.5">
        <span className="text-sm">{t('Логин')}</span>
        <input className="field" value={username} onChange={(e) => setUsername(e.target.value)} autoComplete="username" required />
      </label>
      <label className="block space-y-1.5">
        <span className="text-sm">{t('Пароль')}</span>
        <input className="field" type="password" value={password} onChange={(e) => setPassword(e.target.value)} autoComplete="current-password" required />
      </label>
      {error && error !== hint && <p role="alert" className="text-sm text-red-400">{error}</p>}
      <div className="flex gap-2">
        <button type="button" className="btn" onClick={onBack}>{t('Назад')}</button>
        <button type="submit" disabled={busy || !server.trim() || !username.trim() || !password} className="btn btn-accent flex-1">
          {busy ? t('Подключаюсь…') : t('Подключиться')}
        </button>
      </div>
    </form>
  )
}

export function Connect() {
  const [addingServer, setAddingServer] = useState(false)
  const connectButton = useRef<HTMLButtonElement>(null)
  return (
    <main className="flex h-full overflow-auto p-5">
      <div className="m-auto w-full max-w-md">
        {addingServer ? <ServerForm onBack={() => { setAddingServer(false); requestAnimationFrame(() => connectButton.current?.focus()) }} /> : (
          <section aria-labelledby="welcome-title" className="card flyout space-y-5 p-7">
            <h1 id="welcome-title" className="page-title">Nocturne Player</h1>
            <p className="text-secondary">{t('Слушайте музыку с компьютера или по прямой ссылке. Учётная запись не нужна.')}</p>
            <button type="button" className="btn btn-accent w-full" onClick={() => void store.useOnDevice()}>{t('Начать без сервера')}</button>
            <button ref={connectButton} type="button" className="btn w-full" onClick={() => setAddingServer(true)}>{t('Подключить сервер')}</button>
            <p className="text-sm text-secondary">{t('Если у вас есть музыкальный сервер, его можно подключить сейчас или позже в настройках.')}</p>
          </section>
        )}
      </div>
    </main>
  )
}
