import { openServerForm } from './server-form.mjs'
import assert from 'node:assert/strict'
import { createHash, randomUUID } from 'node:crypto'
import { chromium } from 'playwright-core'

const name = `Ordered playlist ${randomUUID()}`
const ids = ['t2', 't0', 't1']
async function api(endpoint, parameters = []) {
  const salt = randomUUID()
  const token = createHash('md5').update('demo' + salt).digest('hex')
  const query = new URLSearchParams([['u', 'test'], ['s', salt], ['t', token], ['v', '1.16.1'], ['c', 'PlaylistOrderTest'], ['f', 'json'], ...parameters])
  const response = await fetch(`http://127.0.0.1:4533/rest/${endpoint}.view?${query}`)
  assert.equal(response.status, 200)
  const result = (await response.json())['subsonic-response']
  assert.equal(result.status, 'ok')
  return result
}
await api('createPlaylist', [['name', name], ...ids.map((id) => ['songId', id])])
const playlist = (await api('getPlaylists')).playlists.playlist.find((p) => p.name === name)
const executablePath = process.env.CHROME ?? `${process.env.HOME}/Library/Caches/ms-playwright/chromium-1228/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing`
const browser = await chromium.launch({ executablePath, args: ['--autoplay-policy=no-user-gesture-required'] })
const page = await browser.newPage({ viewport: { width: 1280, height: 900 }, locale: 'ru-RU' })
const errors = []
page.on('pageerror', (error) => errors.push(error.message))
const snapshot = () => page.evaluate(async () => {
  const { store } = await import('/src/state/store.ts')
  const q = store.snapshot().queue
  return { shuffle: q?.shuffle, ids: q?.items.map((entry) => entry.song.id), current: q?.current?.song.id }
})
try {
  await page.goto('http://localhost:1431/')
  await openServerForm(page)
  await page.locator('input').nth(0).fill('http://127.0.0.1:4533/desktop-playlist-order')
  await page.locator('input').nth(1).fill('test')
  await page.locator('input').nth(2).fill('demo')
  await page.locator('button[type=submit]').click()
  await page.locator('nav button', { hasText: 'Плейлисты' }).click()
  await page.locator('main button', { hasText: name }).click()
  await page.getByRole('button', { name: 'Слушать', exact: true }).waitFor()
  for (let attempt = 0; attempt < 2; attempt++) {
    await page.getByRole('button', { name: 'Слушать', exact: true }).click()
    await page.waitForFunction(() => document.querySelector('footer .font-semibold')?.textContent === 'Тестовый трек 3')
    assert.deepEqual(await snapshot(), { shuffle: false, ids, current: 't2' })
    for (const title of ['Тестовый трек 1', 'Тестовый трек 2']) {
      await page.getByRole('button', { name: 'Следующий трек', exact: true }).click()
      await page.waitForFunction((value) => document.querySelector('footer .font-semibold')?.textContent === value, title)
    }
    if (attempt === 0) {
      await page.getByRole('button', { name: 'Перемешать', exact: true }).click()
      await page.waitForFunction(() => document.querySelector('footer button[aria-label="Перемешивать"]')?.getAttribute('aria-pressed') === 'true')
      const shuffled = await snapshot()
      assert.equal(shuffled.shuffle, true)
      assert.deepEqual([...shuffled.ids].sort(), [...ids].sort())
    }
  }
  await page.screenshot({ path: '../build/playlist-order/desktop-ordered.png' })
  assert.deepEqual(errors, [])
  console.log('PASS: playlist order preserved, Next follows server order, Shuffle is explicit, Play resets previous shuffle; no runtime errors')
} finally {
  await browser.close()
  await api('deletePlaylist', [['id', playlist.id]])
}
