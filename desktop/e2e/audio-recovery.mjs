import { openServerForm } from './server-form.mjs'
import assert from 'node:assert/strict'
import { chromium, webkit } from 'playwright-core'

const engine = process.env.ENGINE ?? 'chromium'
const browser = engine === 'webkit' ? await webkit.launch({ executablePath: process.env.WEBKIT }) : await chromium.launch({
  executablePath: process.env.CHROME, args: ['--autoplay-policy=no-user-gesture-required'],
})
const page = await browser.newPage({
  locale: 'ru-RU',
  userAgent: engine === 'chromium' ? 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/144.0 Safari/537.36' : undefined,
})
page.setDefaultTimeout(12000)
try {
  const errors = []
  page.on('pageerror', error => errors.push(error.message))
  await page.goto(process.env.BASE ?? 'http://localhost:1431')
  await openServerForm(page)
  const inputs = page.locator('form input')
  await inputs.nth(0).fill(process.env.SERVER ?? 'http://127.0.0.1:4533')
  await inputs.nth(1).fill('test')
  await inputs.nth(2).fill('demo')
  await page.locator('button[type=submit]').click()
  await page.getByRole('button', { name: 'Альбомы', exact: true }).click()
  await page.locator('main .group > button').first().click()
  const row = page.locator('main .song-row').first()
  await row.dblclick()
  await page.evaluate(() => {
    const audio = window.__engine
    audio.setVolume(0.6)
    audio.setRate(1.25)
    audio.setEq({ enabled: true, gains: [0, 2, 0, 0, 0, 0, 0] })
    window.signalRMS = () => {
      if (!audio.analyser) return 0
      const samples = new Float32Array(audio.analyser.fftSize)
      audio.analyser.getFloatTimeDomainData(samples)
      return Math.sqrt(samples.reduce((sum, value) => sum + value * value, 0) / samples.length)
    }
    window.queueSnapshot = () => {
      const key = Object.keys(localStorage).find(name => name.startsWith('nocturne.v2.queue.'))
      if (!key) return undefined
      const { queueState, listening } = JSON.parse(localStorage.getItem(key)).data
      return { id: queueState.current, items: queueState.order, listening: listening?.playId }
    }
  })
  await page.waitForFunction(() => window.signalRMS() > 0.02 && window.queueSnapshot()?.listening)
  const before = await page.evaluate(() => {
    const audio = window.__engine
    audio.seek(1)
    audio.setLevel(audio.deck, 0)
    return window.queueSnapshot()
  })
  await page.waitForFunction(() => window.__engine.position > 1.2 && window.signalRMS() < 0.0001)
  await row.click({ button: 'right' })
  await page.evaluate(() => window.__lastMenu.find(item => item?.text === 'Информация о треке').action())
  const restore = page.getByRole('button', { name: 'Восстановить звук' })
  await restore.waitFor()
  const position = await page.evaluate(() => window.__engine.position)
  await restore.click()
  await page.waitForFunction(t => window.__engine.playing && window.__engine.position >= t - 0.15 && window.signalRMS() > 0.02, position)
  assert.deepEqual(await page.evaluate(() => window.queueSnapshot()), before)
  const output = await page.evaluate(() => {
    const audio = window.__engine
    return { ...audio.outputInfo(audio.deck.songID), speed: audio.element.playbackRate }
  })
  assert.equal(output.route, 'system-default')
  assert.equal(output.eqEnabled, true)
  assert.ok(Math.abs(output.playerVolume - 0.6) < 0.01)
  assert.equal(output.speed, 1.25)
  console.log('PASS', engine, 'output recovered with moving clock, active audio signal, position, queue entries and listening session intact')

  await page.evaluate(() => window.__engine.pause())
  await restore.evaluate(button => button.addEventListener('click', () => { window.pausedAtRestore = window.__engine.position }, { capture: true, once: true }))
  await restore.click()
  await page.waitForFunction(() => {
    const audio = window.__engine
    return audio.element.readyState >= 2 && !audio.element.seeking && !audio.playing && Math.abs(audio.position - window.pausedAtRestore) < 0.1
  })
  assert.deepEqual(await page.evaluate(() => window.queueSnapshot()), before)
  await page.getByRole('button', { name: 'Готово' }).click()
  console.log('PASS', engine, 'recovery while paused preserves position and remains paused')

  await page.locator('footer').getByRole('button', { name: 'Сейчас играет', exact: true }).click()
  const stage = page.getByRole('dialog', { name: 'Сейчас играет' })
  const trigger = stage.getByRole('button', { name: 'Вывод звука', exact: true })
  const outputMenu = stage.getByRole('dialog', { name: 'Вывод звука' })
  await trigger.click()
  await outputMenu.getByRole('button', { name: 'Пропал звук' }).waitFor()
  await page.evaluate(() => {
    window.__TAURI_INTERNALS__ = { invoke: async command => {
      if (command === 'open_sound_settings') window.openedSystemSound = true
    } }
  })
  await outputMenu.getByRole('button', { name: 'Выбрать устройство в системе' }).click()
  await outputMenu.waitFor({ state: 'hidden' })
  assert.equal(await page.evaluate(() => window.openedSystemSound), true)
  await page.evaluate(() => { delete window.__TAURI_INTERNALS__ })
  await trigger.click()
  await page.evaluate(async () => {
    const audio = window.__engine
    audio.seek(1)
    await audio.play()
    audio.setLevel(audio.deck, 0)
  })
  await page.waitForFunction(() => window.__engine.position > 1.2 && window.signalRMS() < 0.0001)
  await outputMenu.getByRole('button', { name: 'Пропал звук' }).click()
  await outputMenu.getByRole('button', {name:'Скопировать отчёт о звуке'}).waitFor()
  const report = await page.evaluate(() => JSON.parse(localStorage.getItem('nocturne.v2.soundReport.device')).data)
  assert.ok(report.events.some(item => item.event === 'restore'))
  assert.ok(report.events.every(item => item.secondsAgo >= 0 && item.secondsAgo <= 30))
  assert.doesNotMatch(JSON.stringify(report), /https?:|demo|access_token/)
  await outputMenu.getByRole('button', {name:'Закрыть'}).click()
  await page.waitForFunction(() => window.__engine.playing && window.signalRMS() > 0.02)
  assert.deepEqual(await page.evaluate(() => window.queueSnapshot()), before)
  await page.keyboard.press('Escape')
  await stage.waitFor({ state: 'hidden' })
  console.log('PASS', engine, 'output menu provides both successful system selection and one-click signal recovery')

  // Ошибка запуска второй деки в момент кроссфейда не должна менять очередь или заглушать первую.
  await page.evaluate(() => {
    const audio = window.__engine
    audio.setFadeSeconds(3)
    const spare = audio.spare.element
    spare.play = () => Promise.reject(new Error('Simulated decoder failure'))
    audio.seek(audio.duration - 1.8)
    void audio.play()
  })
  await page.waitForFunction(() => !window.__engine.spare.songID && window.signalRMS() > 0.02)
  assert.deepEqual(await page.evaluate(() => window.queueSnapshot()), before)
  await page.waitForFunction(id => window.queueSnapshot().id !== id && window.signalRMS() > 0.02, before.id)
  assert.deepEqual(errors, [])
  console.log('PASS', engine, 'failed preloaded transition keeps the current track audible and advances at its actual end')
} catch (error) {
  console.error(await page.evaluate(() => {
    const audio = window.__engine
    return { position: audio?.position, playing: audio?.playing, state: audio?.context?.state, rms: window.signalRMS?.(), dialog: document.querySelector('[role=dialog]')?.innerText }
  }))
  throw error
} finally { await browser.close() }
