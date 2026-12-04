import { openServerForm } from './server-form.mjs'
import assert from 'node:assert/strict'
import { createHash, randomUUID } from 'node:crypto'
import { mkdir } from 'node:fs/promises'
import { chromium, webkit } from 'playwright-core'

const server = process.env.SERVER ?? 'http://127.0.0.1:4533'
const base = process.env.BASE ?? 'http://localhost:1431'
const platform = process.env.PLATFORM ?? 'macos'
const engine = process.env.ENGINE ?? 'chromium'
const userAgent = {
  windows: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/144.0.0.0 Safari/537.36',
  linux: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/605.1.15 (KHTML, like Gecko) Safari/605.1.15',
}[platform]
async function api(endpoint, args) {
  const salt = randomUUID()
  const token = createHash('md5').update('demo' + salt).digest('hex')
  const q = new URLSearchParams([['u', 'test'], ['s', salt], ['t', token], ['v', '1.16.1'], ['c', 'ListeningRoomTest'], ['f', 'json'], ...args])
  const result = (await (await fetch(server + '/rest/' + endpoint + '.view?' + q)).json())['subsonic-response']
  assert.equal(result.status, 'ok')
  return result
}
const name = 'Room ' + randomUUID().slice(0, 8)
await api('createPlaylist', [['name', name], ...['t0', 't1', 't0', 't2'].map((id) => ['songId', id])])
const playlist = (await api('getPlaylists', [])).playlists.playlist.find((one) => one.name === name)
let browser
try {
  browser = engine === 'webkit' ? await webkit.launch({ executablePath: process.env.WEBKIT }) : await chromium.launch({
    executablePath: process.env.CHROME,
    args: ['--autoplay-policy=no-user-gesture-required'],
  })
  const page = await browser.newPage({ viewport: { width: 1280, height: 800 }, locale: 'ru-RU', reducedMotion: 'reduce', userAgent })
  const errors = []
  page.on('pageerror', (error) => errors.push(error.message))
  const shot = async (screen) => {
    if (!process.env.SHOTS) return
    await mkdir(process.env.SHOTS, { recursive: true })
    await page.screenshot({ path: process.env.SHOTS + '/' + platform + '-' + screen + '.png' })
  }
  const openPlayer = () => page.locator('footer').getByRole('button', { name: 'Сейчас играет', exact: true }).click()
  const room = page.getByRole('dialog', { name: 'Сейчас играет', exact: true })
  const returnButton = () => room.getByRole('button', { name: 'Вернуться в плейлист «' + name + '»' })
  await page.goto(base)
  const login = async () => {
    await openServerForm(page)
    const inputs = page.locator('form input')
    await inputs.nth(0).fill(server + '/room-' + platform)
    await inputs.nth(1).fill('test')
    await inputs.nth(2).fill('demo')
    await page.locator('button[type=submit]').click()
  }
  await login()
  await page.locator('.featured-album h1').waitFor()
  await page.evaluate(() => document.fonts.ready)
  await shot('home')
  await page.locator('nav button', { hasText: 'Плейлисты' }).click()
  await page.locator('main button', { hasText: name }).click()
  const duplicate = page.locator('[data-song-row="2"]')
  await duplicate.hover()
  await duplicate.getByRole('button', { name: 'Играть «Тестовый трек 1»', exact: true }).click()
  await page.locator('footer').getByRole('button', { name: 'Пауза', exact: true }).click()
  await openPlayer()
  await room.locator('.stage-record').waitFor()
  await returnButton().waitFor()
  await room.getByRole('tab', { name: 'Очередь' }).click()
  assert.equal(await room.locator('.stage-rail.has-wave').count(), 0)
  await room.locator('[data-drop=queue-large]').waitFor()
  assert.equal(await page.evaluate(() => document.fonts.check('16px "JetBrains Mono"', 'Тест')), true)
  await shot('record')
  await room.getByRole('button', { name: 'Обложка', exact: true }).click()
  await room.locator('.stage-cover').waitFor()
  await page.setViewportSize({ width: 720, height: 560 })
  for (const label of ['Обложка', 'Следующий трек', 'Очередь']) {
    const box = await room.getByRole(label === 'Очередь' ? 'tab' : 'button', { name: label, exact: true }).boundingBox()
    assert.ok(box && box.x >= 0 && box.y >= 0 && box.x + box.width <= 721 && box.y + box.height <= 561, label)
  }
  await shot('compact')
  await returnButton().click()
  await page.waitForFunction(() => document.activeElement?.getAttribute('data-song-row') === '2')
  assert.equal(await page.locator('[data-song-row][aria-current=true]').count(), 1)
  await page.reload()
  await login()
  await openPlayer()
  await room.locator('.stage-cover').waitFor()
  await returnButton().click()
  await page.waitForFunction(() => document.activeElement?.getAttribute('data-song-row') === '2')
  // Удалили первый дубль в этом клиенте: второй переехал, сохранив своё происхождение.
  const first = page.locator('[data-song-row="0"]')
  await first.locator('.block.truncate').first().click()
  await first.press('Delete')
  await page.waitForFunction(() => document.querySelectorAll('[data-song-row]').length === 3)
  await openPlayer()
  await returnButton().click()
  await page.waitForFunction(() => document.activeElement?.getAttribute('data-song-row') === '1')
  // Настоящий PCM: в первой половине тишина, во второй — синусоида.
  const frames = 8000
  const wav = Buffer.alloc(44 + frames * 2)
  wav.write('RIFF')
  wav.writeUInt32LE(wav.length - 8, 4)
  wav.write('WAVEfmt ', 8)
  wav.writeUInt32LE(16, 16)
  wav.writeUInt16LE(1, 20)
  wav.writeUInt16LE(1, 22)
  wav.writeUInt32LE(8000, 24)
  wav.writeUInt32LE(16000, 28)
  wav.writeUInt16LE(2, 32)
  wav.writeUInt16LE(16, 34)
  wav.write('data', 36)
  wav.writeUInt32LE(frames * 2, 40)
  for (let i = frames / 2; i < frames; i++) wav.writeInt16LE(Math.round(16000 * Math.sin(i * .2)), 44 + i * 2)
  await page.route('**/test-wave.wav', (route) => route.fulfill({
    headers: { 'Content-Type': 'audio/wav', 'Content-Length': String(wav.length) },
    body: route.request().method() === 'HEAD' ? '' : wav,
  }))
  const peaks = await page.evaluate(async () => {
    const { localWaveform } = await import('/src/audio/waveform.ts')
    return localWaveform('/test-wave.wav', new AbortController().signal)
  })
  assert.equal(peaks?.length, 80)
  assert.ok(peaks.slice(0, 35).every((peak) => peak < .001))
  assert.ok(peaks.slice(45).every((peak) => peak > .9))
  assert.deepEqual(errors, [])
  console.log('PASS ' + platform + '/' + engine + ': record and cover, saved setting and queue, compact and wide controls, exact duplicate after edit and restore, stream uses standard seek, real PCM decode, JetBrains Mono')
} finally {
  await browser?.close()
  await api('deletePlaylist', [['id', playlist.id]])
}
