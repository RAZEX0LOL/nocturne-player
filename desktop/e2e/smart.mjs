import { openServerForm } from './server-form.mjs'
// Умные плейлисты: создание по правилам, сборка сервером, правка правил. Условия — как у smoke.mjs.
import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import { chromium } from 'playwright-core'
const exe = process.env.CHROME ?? process.env.HOME + '/Library/Caches/ms-playwright/chromium-1228/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing'
const mock = process.env.NOCTURNE_MOCK ?? 'http://127.0.0.1:4533'
const app = process.env.NOCTURNE_UI ?? 'http://localhost:1431/'
const failures = []
const errors = []
const check = (ok, what) => { if (!ok) failures.push(what); console.log(ok ? 'ok  ' : 'FAIL', what) }
const browser = await chromium.launch({ executablePath: exe })
const page = await browser.newPage({ viewport: { width: 1400, height: 900 }, locale: 'ru-RU' })
page.on('pageerror', (e) => errors.push(e.message))
const wait = (ms) => page.waitForTimeout(ms)
const menu = (text) => page.evaluate((text) => window.__lastMenu.find((x) => x && x.text?.startsWith(text))?.action(), text)

const rawRules = {any:[{is:{loved:true}}, {all:[{is:{genre:'Jazz'}}, {gt:{year:1990}}]}], sort:'artist', order:'asc', limit:17}
const originalName = 'Rule test ' + randomUUID()
const renamed = originalName + ' renamed'
const login = await fetch(mock + '/auth/login', {method:'POST', headers:{'Content-Type':'application/json'}, body:JSON.stringify({username:'test',password:'demo'})})
const headers = {'Content-Type':'application/json','X-ND-Authorization':'Bearer ' + (await login.json()).token}
const seeded = await fetch(mock + '/api/playlist', {method:'POST', headers, body:JSON.stringify({name:originalName, rules:rawRules, public:true})})
assert.equal(seeded.status, 200)
const {id} = await seeded.json()
await page.goto(app); await wait(700)
await openServerForm(page)
const inputs = page.locator('input')
await inputs.nth(0).fill(mock); await inputs.nth(1).fill('test'); await inputs.nth(2).fill('demo')
await page.locator('button[type=submit]').click()
await page.locator('nav button', { hasText: 'Альбомы' }).waitFor({ timeout: 15000 }); await wait(1200)

await page.getByRole('button', {name:'Плейлисты', exact:true}).click()
await page.locator('main').getByRole('button', {name:'Новый плейлист',exact:true}).click(); await wait(200)
const items = await page.evaluate(() => window.__lastMenu.filter(Boolean).map((x) => x.text))
check(items.includes('Новый умный плейлист…'), 'в меню «+» есть умный плейлист: ' + items.join(', '))
await menu('Новый умный плейлист'); await wait(400)
check((await page.locator('main h1').innerText()) === 'Новый умный плейлист', 'открылся редактор правил')
await page.locator('main input').first().fill('Любимое умное')
check((await page.locator('[data-rule="0"] select').first().inputValue()) === 'loved', 'первое условие по умолчанию — «В избранном»')
await page.locator('main button', { hasText: 'Сохранить' }).click(); await wait(1500)
check((await page.locator('main h1').innerText()) === 'Любимое умное', 'после сохранения открыт плейлист')
check((await page.locator('main p', { hasText: 'Умный плейлист' }).count()) === 1, 'подписан как умный')
const songs = await page.locator('main .song-row').count()
check(songs === 1, `сервер собрал треки по правилу «в избранном»: ${songs}`)
check(await page.getByRole('button', {name:'Правила',exact:true}).isVisible(), 'у созданного умного плейлиста доступны правила')

// Правка правил: «исполнитель содержит Mock» — подходят все три трека.
await page.locator('main button', { hasText: 'Правила' }).click(); await wait(800)
check((await page.locator('main h1').innerText()) === 'Правила плейлиста', 'правила загрузились с сервера')
check((await page.locator('[data-rule="0"] select').first().inputValue()) === 'loved', 'загруженное условие — «В избранном»')
await page.locator('[data-rule="0"] select').first().selectOption('artist'); await wait(100)
check((await page.locator('[data-rule="0"] select').nth(1).inputValue()) === 'contains', 'у текстового поля условие «содержит»')
await page.locator('[data-rule="0"] input').fill('Mock')
await page.locator('main button', { hasText: 'Сохранить' }).click(); await wait(1500)
check((await page.locator('main .song-row').count()) === 3, 'после правки сервер пересобрал плейлист: 3 трека')
// В умный плейлист нельзя бросать треки и переставлять их — нет подсказки о перетаскивании.
check((await page.locator('main', { hasText: 'Порядок меняется перетаскиванием' }).count()) === 0, 'умный плейлист не правится вручную')
await page.getByRole('button', {name:'Плейлисты',exact:true}).click()
await page.locator('main').getByRole('button', {name:originalName}).click()
await page.getByRole('button', {name:'Правила',exact:true}).click()
await page.getByLabel('Название',{exact:true}).fill(renamed)
await page.getByRole('button',{name:'Сохранить',exact:true}).click()
await page.getByRole('heading',{name:renamed,exact:true}).waitFor()
const result = await (await fetch(mock+'/api/playlist/'+id,{headers})).json()
assert.deepEqual(result.rules, rawRules)
assert.equal(result.public, true)
assert.equal(result.name, renamed)
console.log('PASS rename preserves public visibility, nested rules, sort and limit')
await page.getByRole('button', {name:'Плейлисты',exact:true}).click()
await page.locator('main').getByRole('button', {name:'Новый плейлист',exact:true}).click()
await menu('Новый умный плейлист')
await page.getByRole('button',{name:'Использовать шаблон «Давно не слушал»'}).click()
assert.equal(await page.getByLabel('Название',{exact:true}).inputValue(),'Давно не слушал')
await page.getByLabel('Название',{exact:true}).fill('История ' + originalName)
const createPreset = page.waitForRequest(req=>req.url().endsWith('/api/playlist') && req.method()==='POST')
await page.getByRole('button',{name:'Сохранить',exact:true}).click()
const preset = (await createPreset).postDataJSON().rules
assert.deepEqual(preset, {all:[{gt:{playcount:0}}, {notInTheLast:{lastplayed:90}}], sort:'lastplayed', order:'asc', limit:50})
await page.getByRole('heading', {name:'История '+originalName,exact:true}).waitFor()
console.log('PASS Rediscover template creates an editable Navidrome playlist with the selected rules')
check(errors.length === 0, 'ошибок нет: ' + errors.join(' | '))
console.log('\nИТОГ: провалов', failures.length)
await browser.close()
process.exit(failures.length ? 1 : 0)
