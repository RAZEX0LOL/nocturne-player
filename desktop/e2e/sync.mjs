import { openServerForm } from './server-form.mjs'
// Проверяем передачу между установками одной платформы и старым Subsonic-клиентом.
import assert from 'node:assert/strict'
import { createHash, randomUUID } from 'node:crypto'
import { setTimeout as delay } from 'node:timers/promises'
import { chromium } from 'playwright-core'

const browser = await chromium.launch({
  executablePath: process.env.CHROME ?? process.env.HOME + '/Library/Caches/ms-playwright/chromium-1228/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing',
  args: ['--autoplay-policy=no-user-gesture-required'],
})
const base = process.env.NOCTURNE_MOCK ?? 'http://127.0.0.1:4533'
const app = process.env.NOCTURNE_UI ?? 'http://localhost:1431/'
const songs = ['t0', 't1', 't0', 't2']

async function request(server, endpoint, client, fields = []) {
  const salt = randomUUID()
  const url = new URL(server + '/rest/' + endpoint + '.view')
  url.search = new URLSearchParams([
    ['u', 'test'], ['s', salt], ['t', createHash('md5').update('demo' + salt).digest('hex')],
    ['v', '1.16.1'], ['c', client], ['f', 'json'], ...fields,
  ])
  const response = (await (await fetch(url)).json())['subsonic-response']
  assert.equal(response.status, 'ok', endpoint)
  return response
}

async function checkTransfer(indexed) {
  const server = base + '/' + (indexed ? 'indexed-' : 'legacy-') + randomUUID()
  const writer = indexed ? 'NocturneDesktop-' + randomUUID() : 'Nocturne'
  const fields = songs.map(id => ['id', id])
  fields.push(indexed ? ['currentIndex', '2'] : ['current', 't1'], ['position', '3500'])
  await request(server, indexed ? 'savePlayQueueByIndex' : 'savePlayQueue', writer, fields)
  const context = await browser.newContext({locale: 'ru-RU'})
  try {
    const page = await context.newPage()
    if (indexed) {
      // Сервер различает обновления с точностью до секунды. Все чтения попадают в одну такую секунду.
      const serverTime = new Date(Math.floor(Date.now() / 1000) * 1000).toISOString()
      await page.route('**/rest/getPlayQueueByIndex.view?**', async (route) => {
        const response = await route.fetch()
        const json = await response.json()
        const queue = json['subsonic-response'].playQueueByIndex
        if (queue) queue.changed = serverTime
        await route.fulfill({ response, json })
      })
      await page.addInitScript(() => {
        const now = Date.now.bind(Date)
        Date.now = () => now() + 3_600_000
      })
    }
    await page.goto(app)
    await openServerForm(page)
    await page.getByLabel('Адрес сервера').fill(server)
    await page.getByLabel('Логин').fill('test')
    await page.getByLabel('Пароль', {exact: true}).fill('demo')
    await page.getByRole('button', {name:'Подключиться',exact:true}).click()
    await page.locator('header').waitFor()
    await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')))
    const banner = page.getByRole('status').filter({hasText: indexed ? 'Играло на другом компьютере' : 'Играло на телефоне'})
    await banner.waitFor()
    assert.match(await banner.innerText(), /0:03/)
    await banner.getByRole('button', {name: 'Продолжить'}).click()
    const footer = page.locator('footer')
    await footer.getByText(indexed ? 'Тестовый трек 1' : 'Тестовый трек 2', {exact:true}).waitFor()
    await footer.getByRole('button', {name:'Следующий трек',exact:true}).click()
    await footer.getByText(indexed ? 'Тестовый трек 3' : 'Тестовый трек 1', {exact:true}).waitFor()
    await footer.getByRole('button', {name:'Пауза',exact:true}).click()

    let saved
    for (let attempt = 0; attempt < 30; attempt++) {
      saved = (await request(server, 'getPlayQueue', 'test-reader')).playQueue
      if (saved?.changedBy?.startsWith('NocturneDesktop-') && saved.changedBy !== writer && saved.current === (indexed ? 't2' : 't0')) break
      await delay(250)
    }
    assert.ok(saved?.changedBy?.startsWith('NocturneDesktop-') && saved.changedBy !== writer)
    assert.equal(saved.current, indexed ? 't2' : 't0')
    if (indexed) {
      const byIndex = (await request(server, 'getPlayQueueByIndex', 'test-reader')).playQueueByIndex
      assert.equal(byIndex.currentIndex, 3)
      await checkLocalAndPending(page, server, writer, byIndex)
    }
    console.log(indexed ? 'PASS desktop to desktop, second A at 0:03, next C, distinct sender IDs' : 'PASS legacy queue from Apple, position and next track preserved')
  } finally { await context.close() }
}

async function checkLocalAndPending(page, server, writer, lastSaved) {
  const footer = page.locator('footer')
  const localTitle = 'Файл на этом компьютере'
  await page.evaluate(async ({ path, title }) => {
    const url = performance.getEntriesByType('resource').find((entry) => new URL(entry.name).pathname === '/src/state/store.ts').name
    const { store } = await import(url)
    const song = store.snapshot().queue.current.song
    window.__TAURI_INTERNALS__ = {
      invoke: async (cmd) => cmd === 'local_library'
        ? { tracks: [{ id: 'local:handoff', title, path, duration: 180 }] } : cmd === 'downloads' ? [] : null,
      convertFileSrc: () => path,
    }
    await store.loadOnDisk()
    await store.play([store.snapshot().local[0], song], 0)
  }, { path: base + '/radio', title: localTitle })
  await footer.getByText(localTitle, { exact: true }).waitFor()
  await footer.getByRole('button', { name: 'Пауза', exact: true }).click()
  // По паузе сохранение отложено. Проверяем итог на сервере после отработки таймера.
  await delay(1200)
  const read = async () => (await request(server, 'getPlayQueueByIndex', 'test-reader')).playQueueByIndex
  assert.deepEqual(await read(), lastSaved)
  console.log('PASS playing a local file in a mixed queue leaves the last server position intact')

  await footer.getByRole('button', { name: 'Следующий трек', exact: true }).click()
  await footer.getByRole('button', { name: 'Пауза', exact: true }).click()
  const fields = [...songs.map(id => ['id', id]), ['currentIndex', '2'], ['position', '7300']]
  await request(server, 'savePlayQueueByIndex', writer, fields)
  const foreground = () => page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')))
  await foreground()
  const banner = page.getByRole('status').filter({ hasText: 'Играло на другом компьютере' })
  await banner.waitFor({ timeout: 8000 })
  await delay(4200)
  const pending = await read()
  assert.equal(pending.changedBy, writer)
  assert.equal(pending.currentIndex, 2)
  assert.equal(pending.position, 7300)
  assert.match(await banner.innerText(), /0:07/)
  console.log('PASS a fast local clock accepts a newer remote queue and pending saves preserve it until a decision')
  await banner.getByRole('button', { name: 'Закрыть' }).click()
  await banner.waitFor({ state: 'hidden' })
  const reordered = [['id', 't0'], ['id', 't2'], ['id', 't0'], ['id', 't1'], ['currentIndex', '2'], ['position', '7300']]
  await request(server, 'savePlayQueueByIndex', writer, reordered)
  await foreground()
  await banner.getByRole('button', { name: 'Продолжить' }).click({ timeout: 8000 })
  await footer.getByText('Тестовый трек 1', { exact: true }).waitFor()
  await footer.getByRole('button', { name: 'Следующий трек', exact: true }).click()
  await footer.getByText('Тестовый трек 2', { exact: true }).waitFor()
  console.log('PASS two queues with the same timestamp, sender, track and position are distinguished by their song order')
}

try {
  await checkTransfer(true)
  await checkTransfer(false)
} finally { await browser.close() }
