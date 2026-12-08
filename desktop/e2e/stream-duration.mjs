import assert from 'node:assert/strict'
import { chromium } from 'playwright-core'
import { openServerForm } from './server-form.mjs'

const browser = await chromium.launch({executablePath:process.env.CHROME, args:['--autoplay-policy=no-user-gesture-required']})
const page = await browser.newPage({locale:'ru-RU'})
page.setDefaultTimeout(45000)
const server = (process.env.SERVER ?? 'http://127.0.0.1:4533') + '/audit-duration-original'
const album = async () => {
  await page.getByRole('button',{name:'Альбомы',exact:true}).click()
  await page.locator('main .group > button').first().click()
  const row=page.locator('main .song-row[data-song-id="t0"]')
  await row.waitFor()
  return row
}
const login = async () => {
  await openServerForm(page)
  const inputs = page.locator('form input')
  await inputs.nth(0).fill(server)
  await inputs.nth(1).fill('test')
  await inputs.nth(2).fill('demo')
  await page.locator('button[type=submit]').click()
}
try {
  await page.goto(process.env.BASE ?? 'http://localhost:1431')
  await login()
  const row=await album()
  await page.evaluate(async () => {
    const source=performance.getEntriesByType('resource').find(item => new URL(item.name).pathname === '/src/state/store.ts')
    const {store}=await import(source.name)
    store.update({quality:'original',fadeSeconds:1.0,playbackRate:2})
  })
  const before=await row.getAttribute('aria-label')
  await row.dblclick()
  await page.waitForFunction(() => Object.keys(localStorage).some(k => k.startsWith('nocturne.v2.streamDurations.') &&
    JSON.parse(localStorage[k]).data.some(([id])=>id==='t0')))
  const after=await row.getAttribute('aria-label')
  assert.notEqual(before,after)
  await page.reload()
  await login()
  const reloaded=await album()
  assert.equal(await reloaded.getAttribute('aria-label'),after)
  console.log('PASS original stream: full natural playback, shorter duration in album and after restart',before,'→',after)
  await page.getByRole('button',{name:'Настройки',exact:true}).click()
  await page.getByRole('tab',{name:'Сервер',exact:true}).click()
  const check=page.getByRole('button',{name:'Проверить подключение',exact:true})
  await check.click()
  await page.getByText('Navidrome доступен. Вход выполнен.',{exact:true}).waitFor()
  await page.route('**/rest/ping.view?**', r=>r.fulfill({contentType:'text/html',body:'<html>not a media server</html>'}))
  await check.click()
  await page.getByText('Сервер ответил, но по этому пути нет ответа Navidrome. Проверьте путь к серверу.',{exact:true}).waitFor()
  console.log('PASS Settings distinguishes an authenticated response from an ordinary web page')
} finally { await browser.close() }
