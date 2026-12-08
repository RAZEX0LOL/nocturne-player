import assert from 'node:assert/strict'
import { chromium, webkit } from 'playwright-core'
import { openServerForm } from './server-form.mjs'

const engine = process.env.ENGINE ?? 'chromium'
const base = process.env.BASE ?? 'http://localhost:1431'
const server = process.env.SERVER ?? 'http://127.0.0.1:4533'
const tailnet = new URL('/music', server)
tailnet.hostname = 'nas.example.ts.net'
const browser = engine === 'webkit' ? await webkit.launch({ executablePath: process.env.WEBKIT }) : await chromium.launch({
  executablePath: process.env.CHROME ?? process.env.HOME + '/Library/Caches/ms-playwright/chromium_headless_shell-1228/chrome-headless-shell-mac-arm64/chrome-headless-shell',
  args: [`--host-resolver-rules=MAP ${tailnet.hostname} ${new URL(server).hostname}`, '--no-proxy-server'],
})
const page = await browser.newPage({ locale: 'ru-RU' })
page.setDefaultTimeout(9000)
const btn = name => page.getByRole('button', { name, exact: true })
try {
  await page.goto(base)
  await btn('Начать без сервера').waitFor()
  assert.equal(await page.getByLabel('Адрес сервера').count(), 0)
  await btn('Подключить сервер').click()
  const address = page.getByLabel('Адрес сервера')
  const hint = page.locator('#server-address-hint')
  const requested = new Set()
  page.on('response', response => {
    const url = new URL(response.url())
    if (url.origin === tailnet.origin && response.ok()) requested.add(url.pathname)
  })
  // В Chromium имя разрешает тестовый DNS. В WebKit оно направляется на тот же мок через Playwright.
  if (engine === 'webkit') await page.route(url => url.origin === tailnet.origin, async route => {
    const target = new URL(route.request().url())
    const result = await route.fetch({ url: new URL(target.pathname + target.search, server).href })
    await route.fulfill({ response: result })
  })
  await address.fill('HTTP://NAS.example.ts.net:4533/music')
  assert.match(await hint.innerText(), /Включите Tailscale.*порт и путь Navidrome/)
  assert.equal(await page.getByRole('alert').count(), 0)
  await address.fill('http://account:example-secret@nas.example.ts.net/?key=example-token')
  assert.match(await hint.innerText(), /без логина, пароля/)
  assert.doesNotMatch(await hint.innerText(), /example-secret|example-token|account/)
  await page.getByLabel('Логин').fill('test')
  await page.getByLabel('Пароль', { exact: true }).fill('demo')
  await address.fill('http://nas.example.ts.net.example.com')
  assert.match(await hint.innerText(), /^Для публичного адреса/)
  await btn('Подключиться').click()
  assert.match(await page.getByRole('alert').innerText(), /^Для публичного адреса/)
  for (const value of ['https://nas.example.ts.net/music', 'http://100.100.10.20:4533/music', 'http://nas:4533/music']) {
    await address.fill(value)
    assert.equal(await hint.count(), 0)
    assert.equal(await page.getByRole('alert').count(), 0)
  }
  const english = await browser.newPage({ locale: 'en-US' })
  await english.goto(base)
  await english.getByRole('button', { name: 'Connect a server', exact: true }).click()
  await english.getByLabel('Server address').fill('http://nas.example.ts.net.:4533')
  assert.match(await english.locator('#server-address-hint').innerText(), /Connect this computer to Tailscale.*port and path/)
  await english.close()
  await page.getByRole('form').getByRole('button', { name: 'Назад' }).click()
  await btn('Начать без сервера').click()
  await page.getByRole('heading', { name: 'Обзор' }).waitFor()
  await page.reload()
  await page.getByRole('heading', { name: 'Обзор' }).waitFor()
  assert.equal(await btn('Начать без сервера').count(), 0)
  await openServerForm(page)
  await page.getByLabel('Адрес сервера').fill(tailnet.href)
  await page.getByLabel('Логин').fill('test')
  await page.getByLabel('Пароль', { exact: true }).fill('incorrect')
  await btn('Подключиться').click()
  await page.getByRole('alert').waitFor()
  await page.getByLabel('Пароль', { exact: true }).fill('demo')
  await btn('Подключиться').click()
  await btn('Главная').waitFor()
  assert.ok(requested.has('/music/rest/ping.view'))
  await btn('Альбомы').click()
  await page.locator('main .group > button').first().click()
  await page.locator('main [data-song-row]').first().dblclick()
  await page.locator('footer').getByRole('button', { name: 'Пауза', exact: true }).first().waitFor()
  await page.waitForFunction(() => /0:[0-5][1-9]/.test(document.querySelector('footer span.tabular-nums')?.textContent ?? ''))
  assert.ok(requested.has('/music/rest/stream.view'))
  console.log('PASS MagicDNS HTTP: settings sign-in and playback with original host, port and path; RU/EN help, valid local addresses and rejected lookalike')
  await btn('Настройки').click()
  await page.getByRole('tab', { name: 'Сервер', exact: true }).click()
  await btn('Сменить сервер').click()
  await page.getByRole('form').getByRole('button', { name: 'Назад' }).click()
  await btn('Отключить сервер').click()
  await page.getByRole('heading', { name: 'Обзор' }).waitFor()
  await page.reload()
  await btn('Настройки').waitFor()
  assert.equal(await btn('Начать без сервера').count(), 0)
  const legacy = await browser.newPage({ locale: 'en-US' })
  const titles = ['Quiet Hours', 'Night Drive', 'First Light', 'River Walk']
  const sample = Buffer.from(await (await fetch(server + '/radio')).arrayBuffer())
  // Треки должны оставаться длиннее прогона и при медленной отрисовке CI.
  const audio = Buffer.concat([sample.subarray(0, 44), ...Array(12).fill(sample.subarray(44))])
  audio.writeUInt32LE(audio.length - 8, 4)
  audio.writeUInt32LE(audio.length - 44, 40)
  await legacy.route('**/saved/**', route => {
    const range = /^bytes=(\d+)-(\d*)$/.exec(route.request().headers().range ?? '')
    const start = Number(range?.[1] || 0)
    const end = range?.[2] ? Math.min(Number(range[2]), audio.length - 1) : audio.length - 1
    const headers = { 'Accept-Ranges': 'bytes', 'Content-Type': 'audio/wav' }
    if (range) headers['Content-Range'] = `bytes ${start}-${end}/${audio.length}`
    return route.fulfill({ status: range ? 206 : 200, headers, body: audio.subarray(start, end + 1) })
  })
  await legacy.addInitScript(({ titles, duration }) => {
    localStorage.setItem('nocturne.serverless', '1')
    const files = titles.map((title, i) => ({ id: 'local:' + i, title, artist: 'Nocturne', path: '/saved/' + i, duration }))
    window.__TAURI_INTERNALS__ = {
      transformCallback: () => 1, metadata: { currentWindow: { label: 'main' }, currentWebview: { label: 'main' } },
      convertFileSrc: path => location.origin + path,
      invoke: async (cmd) => {
        if (cmd === 'plugin:dialog|open') return files.map(song => song.path)
        if (cmd === 'import_items') { localStorage.setItem('fixture.filesAdded', '1'); return { added: files.length, skipped: 0, failed: [] } }
        if (cmd === 'local_library') return { tracks: localStorage.getItem('fixture.filesAdded') ? files : [] }
        if (cmd === 'downloads') return []
        return null
      },
    }
  }, { titles, duration: (audio.length - 44) / 44100 })
  await legacy.goto(base)
  await legacy.getByRole('button', { name: 'Settings', exact: true }).waitFor()
  assert.equal(await legacy.getByRole('button', { name: 'Start without a server' }).count(), 0)
  const localButton = (name) => legacy.getByRole('button', { name, exact: true })
  const main = legacy.locator('main')
  await main.getByRole('heading', { name: 'Overview' }).waitFor()
  assert.equal(await main.getByRole('button').count(), 1)
  await localButton('Add music').click()
  await localButton('Back').click()
  await main.getByRole('heading', { name: 'Overview' }).waitFor()
  await localButton('Add music').click()
  await localButton('Add files').click()
  await main.locator('[data-song-row]').last().waitFor()
  assert.equal(await main.locator('[data-song-row]').count(), 4)
  await localButton('Overview').click()
  assert.equal(await main.locator('[data-song-row]').count(), 0)
  await main.getByText('From your library').waitFor()
  await localButton('Play imported music').click()
  await main.getByRole('button', { name: 'Pause', exact: true }).waitFor()
  await legacy.waitForFunction(() => Number(document.querySelector('.device-highlight-time')?.textContent?.split(':')[1]?.split(' ')[0]) >= 2)
  await main.getByRole('button', { name: 'Pause', exact: true }).click()
  const time = main.locator('.device-highlight-time')
  const before = await time.innerText()
  const expectedSong = await main.locator('.device-highlight-title').innerText()
  const next = await main.locator('.home-queue-song strong').allTextContents()
  assert.equal(next.length, 2)
  const queueNames = () => legacy.locator('aside [data-drop="queue"] [data-drop-row] button').allTextContents()
  await main.getByRole('button', { name: 'Open queue' }).click()
  assert.equal(await legacy.locator('aside [data-drop="queue"] [data-drop-row]').count(), 3)
  const fullQueue = await queueNames()
  await localButton('Hide').click()
  await legacy.reload()
  await main.getByRole('button', { name: 'Continue', exact: true }).waitFor()
  await main.getByText('Paused', { exact: true }).waitFor()
  await legacy.waitForFunction(time => document.querySelector('.device-highlight-time')?.textContent === time, before)
  assert.equal(await main.locator('.device-highlight-title').innerText(), expectedSong)
  assert.deepEqual(await main.locator('.home-queue-song strong').allTextContents(), next)
  await main.getByRole('button', { name: 'Continue', exact: true }).click()
  await main.getByRole('button', { name: 'Pause', exact: true }).waitFor()
  await main.getByRole('button', { name: 'Open queue' }).click()
  assert.deepEqual(await queueNames(), fullQueue)
  await localButton('Hide').click()
  await main.locator('.home-queue-song').last().click()
  await main.getByRole('heading', { name: next[1], exact: true }).waitFor()
  await localButton('Library').click()
  assert.equal(await main.locator('[data-song-row]').count(), 4)
  console.log('PASS on-device overview: one import action, full library, play imported files, two of three upcoming, resume queue and position after reload')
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
