import { openServerForm } from './server-form.mjs'
import assert from 'node:assert/strict'
import { mkdir } from 'node:fs/promises'
import { chromium } from 'playwright-core'

const browser = await chromium.launch({
  executablePath: process.env.CHROME ?? process.env.HOME + '/Library/Caches/ms-playwright/chromium-1228/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing',
  args: ['--autoplay-policy=no-user-gesture-required'],
})
const page = await browser.newPage({ locale: 'ru-RU', viewport: { width: 1240, height: 820 }, reducedMotion: 'reduce' })
const errors = []
page.on('pageerror', (error) => errors.push(error.message))
const capture = async (name) => {
  if (!process.env.SHOTS) return
  await mkdir(process.env.SHOTS, { recursive: true })
  await page.screenshot({ path: process.env.SHOTS + '/' + name + '.png' })
}
const accent = () => page.evaluate(() => document.documentElement.style.getPropertyValue('--accent'))
const nav = (name) => page.getByRole('navigation').getByRole('button', { name, exact: true })
const albumName = process.env.ALBUM ?? 'Mock Album'
try {
  await page.goto(process.env.BASE ?? 'http://localhost:1431/')
  await openServerForm(page)
  const inputs = page.locator('form input')
  await inputs.nth(0).fill(process.env.SERVER ?? 'http://127.0.0.1:4533/indigo-desktop')
  await inputs.nth(1).fill('test')
  await inputs.nth(2).fill('demo')
  await page.locator('button[type=submit]').click()
  await nav('Альбомы').waitFor()
  assert.equal((await accent()).toLowerCase(), '#a6adff')
  const colors = await page.evaluate(() => {
    const root = getComputedStyle(document.documentElement)
    return {
      background: getComputedStyle(document.querySelector('.workspace main')).backgroundColor,
      surface: root.getPropertyValue('--surface').trim(),
      raised: root.getPropertyValue('--surface-strong').trim(),
      accent: root.getPropertyValue('--accent').trim().toLowerCase(),
    }
  })
  assert.deepEqual(colors, { background: 'rgb(13, 16, 22)', surface: '#151a23', raised: '#222a37', accent: '#a6adff' })
  console.log('Computed dark Indigo:', colors)
  if (!process.env.ALBUM) {
    await page.locator('main .featured-album').waitFor()
    assert.equal(await page.getByRole('button', { name: 'Слушать альбом ' + albumName, exact: true }).count(), 1)
    await capture('home-single')
  }

  await nav('Альбомы').click()
  await page.getByText(albumName, { exact: true }).first().click()
  await page.locator('.album-sleeve img').waitFor()
  const heart = page.locator('.album-heart')
  const initial = await heart.getAttribute('aria-pressed')
  const changeFavorite = page.waitForRequest((req) => {
    const address = new URL(req.url())
    return /\/(unstar|star)(\.view)?$/.test(address.pathname) && address.searchParams.has('albumId')
  })
  await heart.click()
  await changeFavorite
  await page.waitForFunction((pressed) => document.querySelector('.album-heart')?.getAttribute('aria-pressed') !== pressed, initial)
  await heart.click()
  await page.waitForFunction((pressed) => document.querySelector('.album-heart')?.getAttribute('aria-pressed') === pressed, initial)
  await page.getByRole('button', { name: 'Слушать', exact: true }).click()
  const pause = page.locator('footer').getByRole('button', { name: 'Пауза', exact: true })
  await page.waitForFunction(() => Number(document.querySelector('footer input[aria-label="Перемотка"]')?.value) > 0)
  await pause.click()
  assert.equal(await page.getByText('Не удалось начать воспроизведение.', { exact: true }).count(), 0)
  assert.equal(await page.locator('footer [aria-label="Перемешивать"]').getAttribute('aria-pressed'), 'false')
  assert.equal(await page.locator('footer .font-semibold').first().innerText(), await page.locator('main .song-row .block.truncate').first().innerText())
  await capture('album-desktop')
  await page.locator('footer [aria-label="Очередь"]').click()
  await page.locator('aside .queue-current').waitFor()
  await capture('queue-desktop')
  await page.setViewportSize({ width: 720, height: 560 })
  await page.locator('aside [aria-label="Скрыть"]').click()
  await capture('album-compact')
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true)
  const play = await page.locator('footer [aria-label="Воспроизвести"]').boundingBox()
  assert.ok(play && play.x >= 0 && play.y + play.height <= 560)
  await page.locator('footer [aria-label="Сейчас играет"]').click()
  await page.getByRole('tab', { name: 'Очередь' }).click()
  assert.ok(await page.locator('.stage-side [data-drop="queue-large"]').isVisible())
  await capture('player-compact')
  await page.setViewportSize({ width: 1240, height: 820 })
  await capture('player-desktop')
  await page.keyboard.press('Escape')
  await nav('Настройки').click()
  const option = (name) => page.getByRole('radio', { name, exact: true })
  await option('Индиго').focus()
  await page.keyboard.press('ArrowRight')
  assert.ok(await option('Кобальт').isChecked())
  const theme = (name) => page.getByRole('radiogroup', { name: 'Тема' }).getByRole('radio', { name, exact: true })
  for (const [name, dark, light] of [['Индиго', '#a6adff', '#514bca'], ['Кобальт', '#7eacff', '#2855b6'], ['Ирис', '#b59aff', '#6d3fb2']]) {
    await option(name).check()
    assert.equal((await accent()).toLowerCase(), dark)
    await theme('Светлая').click()
    assert.equal((await accent()).toLowerCase(), light)
    await theme('Тёмная').click()
  }
  await option('Свой').check()
  await page.getByRole('button', { name: '#4ade80' }).click()
  assert.equal(await accent(), '#4ade80')
  await option('Классический фиолетовый').check()
  assert.equal((await accent()).toLowerCase(), '#a78bfa')
  await option('Индиго').check()
  await theme('Светлая').click()
  await capture('appearance-light')
  await nav('Альбомы').click()
  await page.getByText(albumName, { exact: true }).first().click()
  await page.locator('.album-sleeve img').waitFor()
  await capture('album-light')
  await nav('Настройки').click()
  await option('Свой').check()
  await page.reload()
  await page.waitForFunction(() => document.documentElement.style.getPropertyValue('--accent') === '#216238')
  assert.equal(await page.evaluate(() => JSON.parse(localStorage.getItem('nocturne.settings')).accentColor), '#4ade80')
  assert.deepEqual(errors, [])
  console.log('PASS: default, 3 palettes in both themes, custom persistence, legacy accent, album favourite round trip, album order, keyboard palette navigation, mini transport, queue, 720×560 player, artwork and overflow')
} finally {
  await browser.close()
}
