import assert from 'node:assert/strict'
import { chromium, webkit } from 'playwright-core'
import { openServerForm } from './server-form.mjs'

const engine = process.env.ENGINE ?? 'chromium'
const browser = engine === 'webkit' ? await webkit.launch({ executablePath: process.env.WEBKIT }) : await chromium.launch({ executablePath: process.env.CHROME ?? process.env.HOME + '/Library/Caches/ms-playwright/chromium_headless_shell-1228/chrome-headless-shell-mac-arm64/chrome-headless-shell' })
const base = process.env.BASE ?? 'http://localhost:1431'
const server = process.env.SERVER ?? 'http://127.0.0.1:4533'
const page = await browser.newPage({ locale: 'ru-RU' })
page.setDefaultTimeout(9000)
const btn = name => page.getByRole('button', { name, exact: true })
try {
  await page.goto(base)
  await btn('Начать без сервера').waitFor()
  assert.equal(await page.getByLabel('Адрес сервера').count(), 0)
  await btn('Подключить сервер').click()
  await page.getByLabel('Адрес сервера').fill('https://example.test')
  await page.getByRole('form').getByRole('button', { name: 'Назад' }).click()
  await btn('Начать без сервера').click()
  await page.getByRole('heading', { name: 'На компьютере' }).waitFor()
  await page.reload()
  await page.getByRole('heading', { name: 'На компьютере' }).waitFor()
  assert.equal(await btn('Начать без сервера').count(), 0)
  await openServerForm(page)
  await page.getByLabel('Адрес сервера').fill(server)
  await page.getByLabel('Логин').fill('test')
  await page.getByLabel('Пароль', { exact: true }).fill('incorrect')
  await btn('Подключиться').click()
  await page.getByRole('alert').waitFor()
  await page.getByLabel('Пароль', { exact: true }).fill('demo')
  await btn('Подключиться').click()
  await btn('Главная').waitFor()
  await btn('Настройки').click()
  await page.getByRole('tab', { name: 'Сервер', exact: true }).click()
  await btn('Сменить сервер').click()
  await page.getByRole('form').getByRole('button', { name: 'Назад' }).click()
  await btn('Отключить сервер').click()
  await page.getByRole('heading', { name: 'На компьютере' }).waitFor()
  await page.reload()
  await btn('Настройки').waitFor()
  assert.equal(await btn('Начать без сервера').count(), 0)
  const legacy = await browser.newPage({ locale: 'en-US' })
  await legacy.addInitScript(() => localStorage.setItem('nocturne.serverless', '1'))
  await legacy.goto(base)
  await legacy.getByRole('button', { name: 'Settings', exact: true }).waitFor()
  assert.equal(await legacy.getByRole('button', { name: 'Start without a server' }).count(), 0)
  const existing = await browser.newPage({ locale: 'ru-RU' })
  await existing.addInitScript(server => {
    const account = 'test@' + server
    localStorage.setItem('nocturne.account', account)
    window.__TAURI_INTERNALS__ = {
      transformCallback: () => 1, metadata: { currentWindow: { label: 'main' }, currentWebview: { label: 'main' } },
      invoke: async (cmd, args) => {
        if (cmd === 'load_credentials' && args.account === account) return { server, username: 'test', password: 'demo' }
        if (cmd === 'local_library') return { tracks: [] }
        if (cmd === 'downloads') return []
        return null
      },
    }
  }, server)
  await existing.goto(base)
  await existing.getByRole('button', { name: 'Главная', exact: true }).waitFor()
  await existing.reload()
  await existing.getByRole('button', { name: 'Главная', exact: true }).waitFor()
  assert.equal(await existing.getByRole('button', { name: 'Начать без сервера' }).count(), 0)
  console.log('PASS fresh launch, back, local relaunch, failed sign-in and retry, switch cancellation, disconnect and relaunch, legacy local profile and existing native account restart')
} finally { await browser.close() }
