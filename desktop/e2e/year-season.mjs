import assert from 'node:assert/strict'
import { chromium } from 'playwright-core'

const browser = await chromium.launch({executablePath: process.env.CHROME})
const page = await browser.newPage({locale: 'ru-RU', timezoneId: 'Europe/Saratov'})
page.setDefaultNavigationTimeout(120_000)
const button = name => page.getByRole('button', {name, exact: true})
const homeEntry = page.locator('button.year-entry')
const recap = page.locator('[data-year-recap]')
const settings = button('Настройки')
const settingsEntry = button('Открыть итоги')
const libraryTab = page.getByRole('tab', {name: 'Медиатека', exact: true})
let storeURL
page.on('response', response => {
  if (new URL(response.url()).pathname === '/src/state/store.ts') storeURL = response.url()
})
async function navigate(action, kind) {
  return page.evaluate(async ({action,kind,url}) => {
    const {store} = await import(url)
    if (action === 'back') store.back()
    else store[action]({kind})
    return store.snapshot().view.kind
  }, {action,kind,url: storeURL})
}

const endpoint = 'https://nocturne.razex.online/recap-time'
const nonces = new Set()
let date = '2026-11-30T23:59:40Z'
let offline = false
await page.route(endpoint + '?*', async route => {
  const request = route.request()
  const url = new URL(request.url())
  assert.equal(request.method(), 'GET')
  assert.deepEqual([...url.searchParams.keys()], ['v'])
  const nonce = url.searchParams.get('v')
  assert.ok(nonce && !nonces.has(nonce))
  nonces.add(nonce)
  for (const header of ['authorization','cookie','referer']) assert.equal(await request.headerValue(header), null)
  if (offline) return route.abort('internetdisconnected')
  return route.fulfill({status: 204, headers: {Date: new Date(date).toUTCString(),
    'Cache-Control':'no-store','Access-Control-Allow-Origin':'*','Access-Control-Expose-Headers':'Date, Age'}})
})
try {
  // В Саратове декабрь уже наступил, но проверка и подсказка работают по UTC.
  await page.clock.install({time: new Date('2026-11-30T23:59:00Z')})
  await page.clock.pauseAt(new Date('2026-11-30T23:59:10Z'))
  await page.goto(process.env.BASE ?? 'http://127.0.0.1:1431', {waitUntil:'domcontentloaded'})
  await button('Начать без сервера').click()
  await settings.waitFor()
  assert.equal(await homeEntry.count(), 0)
  assert.equal(await navigate('open','year'), 'home')
  await settings.click()
  await libraryTab.click()
  assert.equal(await settingsEntry.count(), 0)
  await page.clock.fastForward(50_000)
  await settingsEntry.waitFor()
  assert.equal(nonces.size, 0)
  await settingsEntry.click()
  await page.getByText('Итоги доступны с 1 по 31 декабря по UTC.').waitFor()
  assert.equal(await recap.count(), 0)
  await navigate('back')
  assert.equal(nonces.size, 1)
  console.log('PASS UTC hint alone sends no request; forged December and November server date reveal no recap')

  offline = true
  await homeEntry.click()
  await button('Повторить').waitFor()
  assert.equal(await recap.count(), 0)
  offline = false
  date = '2026-12-31T23:59:55Z'
  await button('Повторить').click()
  await recap.waitFor()
  assert.equal(await recap.locator('.year-selector span').innerText(), '2026')
  assert.equal(nonces.size, 3)
  await navigate('back')
  offline = true
  await homeEntry.click()
  await recap.waitFor()
  assert.equal(nonces.size, 3)
  await page.clock.fastForward(4000)
  await recap.waitFor({state:'detached'})
  assert.equal(await navigate('back'), 'home')
  assert.equal(nonces.size, 3)
  await homeEntry.click()
  await button('Повторить').waitFor()
  assert.equal(await recap.count(), 0)
  console.log('PASS retry unlocks; offline re-entry uses the grant; trusted New Year expires it while the device still shows December')

  offline = false
  date = '2026-12-15T00:00:00Z'
  await button('Повторить').click()
  await recap.waitFor()
  await navigate('open','local')
  await page.clock.setSystemTime(new Date('2025-12-15T00:00:00Z'))
  await page.evaluate(() => window.dispatchEvent(new Event('focus')))
  await page.waitForFunction(async url => (await import(url)).store.snapshot().confirmedRecapYear === undefined, storeURL)
  assert.equal(await navigate('back'), 'home')
  await homeEntry.click()
  await recap.waitFor()
  assert.equal(await recap.locator('.year-selector span').innerText(), '2026')
  const before = nonces.size
  offline = true
  await page.reload()
  await homeEntry.click()
  await button('Повторить').waitFor()
  assert.equal(await recap.count(), 0)
  assert.equal(nonces.size, before+1)
  console.log('PASS clock rollback invalidates browser grant; history cannot reopen it; year uses server time; reload requires a new check')
} finally { await browser.close() }
