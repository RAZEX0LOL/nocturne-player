import { openServerForm } from './server-form.mjs'
import assert from 'node:assert/strict'
import { mkdir, mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { chromium, webkit } from 'playwright-core'

const engine = process.env.ENGINE ?? 'chromium'
const platform = engine === 'webkit' ? 'macos' : 'windows'
const executablePath = engine === 'webkit' ? process.env.WEBKIT : process.env.CHROME
const server = process.env.SERVER ?? 'http://127.0.0.1:4533'
const base = process.env.BASE ?? 'http://localhost:1431'
const output = process.env.SHOTS
const launcher = engine === 'webkit' ? webkit : chromium
const profile = await mkdtemp(join(tmpdir(), 'nocturne-settings-'))
const options = { viewport: { width:1280, height:800 }, locale:'ru-RU', colorScheme:'dark',
  userAgent: platform === 'windows' ? 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/144.0 Safari/537.36' : undefined }
let context = await launcher.launchPersistentContext(profile, {...options, executablePath})
let page = await context.newPage()
const errors = []
const attach = () => {
  page.on('pageerror', error => errors.push(error.message))
  page.setDefaultTimeout(20000)
}
attach()
const radio = (label, group) => (group ? page.getByRole('radiogroup',{name:group,exact:true}):page).getByRole('radio',{name:label,exact:true})
const tab = name => page.getByRole('tab',{name,exact:true})
const button = name => page.getByRole('button',{name,exact:true})
const settings = () => page.evaluate(() => JSON.parse(localStorage.getItem('nocturne.settings')))
const capture = async name => {
  if (!output) return
  await mkdir(output,{ recursive:true })
  await page.mouse.move(1,1)
  await page.evaluate(()=>document.fonts.ready)
  await page.screenshot({path:output+'/'+platform+'-'+name+'.png'})
}
const token = name => page.evaluate(name => {
  const b=document.createElement('i'); b.style.backgroundColor='var('+name+')'; document.body.append(b)
  const color=getComputedStyle(b).backgroundColor; b.remove(); return color
}, name)
const enter = async () => {
  await page.goto(base)
  const form=page.locator('form input')
  await button('Начать без сервера').or(button('Настройки')).first().waitFor()
  if (!await button('Главная').isVisible()) {
    await openServerForm(page)
    await form.nth(0).fill(server)
    await form.nth(1).fill('test')
    await form.nth(2).fill('demo')
    await page.locator('button[type=submit]').click()
  }
  await button('Настройки').click()
  await page.locator('.style-preview').waitFor()
}
try {
  // Данные профиля до добавления палитр. Не подмешиваем настройки повторно после перезапуска.
  await page.goto(base)
  await page.evaluate(()=>localStorage.setItem('nocturne.settings',JSON.stringify({theme:'light',accent:'brand',accentColor:'#69a783',corners:'round',quality:'mp3Medium',volume:.43})))
  await enter()
  assert.ok(await radio('Классический фиолетовый').isChecked())
  assert.ok(await radio('Оригинальная').isChecked())
  assert.ok(await radio('Светлая','Тема').isChecked())
  await radio('Тёмная','Тема').check()
  const standards = [
    ['Полночь','rgb(11, 17, 34)','rgb(243, 246, 255)'],
    ['Хвоя','rgb(13, 25, 21)','rgb(242, 247, 241)'],
    ['Слива','rgb(25, 18, 28)','rgb(250, 244, 250)'],
  ]
  for (const [label,dark,light] of standards) {
    await radio(label).check()
    assert.equal(await token('--layer'),dark)
    await radio('Светлая','Тема').check()
    assert.equal(await token('--layer'),light)
    await radio('OLED-чёрная','Тема').check()
    assert.equal(await token('--layer'),'rgb(0, 0, 0)')
    await radio('Тёмная','Тема').check()
  }
  await radio('Как в системе','Тема').check()
  await page.emulateMedia({colorScheme:'light'})
  await page.waitForFunction(()=>document.documentElement.dataset.theme==='light')
  await page.emulateMedia({colorScheme:'dark'})
  await page.waitForFunction(()=>document.documentElement.dataset.theme==='dark')
  await radio('Тёмная','Тема').check()
  await radio('Полночь').check()
  for (const [label,color] of [['Лагуна','#55D6CF'],['Ледник','#88CBF0'],['Орхидея','#E5A3ED'],['Малина','#FF92AD']]) {
    await radio(label).check()
    assert.equal(await page.evaluate(()=>document.documentElement.style.getPropertyValue('--accent')),color)
    assert.equal(await token('--layer'),'rgb(11, 17, 34)')
  }
  await radio('Ледник').check()
  await capture('appearance')
  await radio('Свой').check()
  await button('#4ade80').click()
  await page.getByRole('checkbox',{name:'Повышенный контраст'}).check()
  assert.equal(await token('--stroke'),'rgb(141, 153, 169)')
  await button('Сохранить стиль').click()
  assert.equal((await settings()).savedStyle.accentColor,'#4ade80')
  await radio('Хвоя').check()
  await radio('Светлая','Тема').check()
  await radio('Лагуна').check()
  await page.getByRole('checkbox',{name:'Повышенный контраст'}).uncheck()
  await page.locator('main').evaluate(el=>el.scrollTo(0,0))
  await capture('appearance-light')
  await tab('Плеер и текст').click()
  await radio('Обложка','Вид плеера').check()
  await radio('Крупный','Размер текста песни').check()
  await capture('player')
  await tab('Медиатека').click()
  await radio('Компактная','Плотность списков').check()
  await capture('library')
  await tab('Звук и воспроизведение').click()
  await page.getByLabel('Качество потока',{exact:true}).selectOption('mp3Low')
  await capture('audio')
  await button('Бас').click()
  assert.ok(await page.getByRole('checkbox',{name:'Эквалайзер',exact:true}).isChecked())
  await page.locator('.eq-bands').scrollIntoViewIfNeeded()
  await capture('equalizer')
  // Нативный мост имитирует только получение версии. В окне браузера системные настройки обычно скрыты.
  await page.evaluate(()=>{window.__TAURI_INTERNALS__={invoke:async cmd=>cmd==='plugin:app|version'?'1.1.114':null}})
  await tab('Приложение').click()
  await page.getByRole('checkbox',{name:'Статус в Discord'}).waitFor()
  await capture('application')
  await page.evaluate(()=>delete window.__TAURI_INTERNALS__)
  await tab('Приложение').press('Home')
  assert.ok(await tab('Оформление').getAttribute('aria-selected')==='true')
  await button('Применить стиль').click()
  let restored = await settings()
  assert.equal(restored.surfacePalette,'midnight'); assert.equal(restored.theme,'dark')
  assert.equal(restored.accent,'custom'); assert.equal(restored.highContrast,true)
  assert.equal(restored.corners,'round'); assert.equal(restored.playerArtwork,'cover'); assert.equal(restored.quality,'mp3Low')
  await context.close()
  context=await launcher.launchPersistentContext(profile, {...options, executablePath})
  page=await context.newPage()
  attach()
  await enter()
  assert.ok(await radio('Полночь').isChecked()); assert.ok(await radio('Свой').isChecked())
  assert.ok(await page.getByRole('checkbox',{name:'Повышенный контраст'}).isChecked())
  restored=await settings(); assert.equal(restored.volume,.43); assert.equal(restored.accentColor,'#4ade80')
  assert.equal(await token('--layer'),'rgb(11, 17, 34)')
  await button('Настройки').click()
  await page.locator('.featured-album').waitFor()
  assert.equal(await page.locator('.workspace main').evaluate(el=>getComputedStyle(el).backgroundColor),'rgb(11, 17, 34)')
  await page.locator('.featured-actions .btn-accent').click()
  await page.locator('footer').getByRole('button',{name:'Сейчас играет',exact:true}).click()
  await page.locator('.now-playing button.stage-cover').waitFor()
  await page.keyboard.press('Escape')
  await page.locator('.now-playing').waitFor({state:'hidden'})
  await button('Настройки').click()
  await page.setViewportSize({width:720,height:560})
  await radio('125%','Масштаб интерфейса').check()
  for (const width of [720,850,1024]) {
    await page.setViewportSize({width,height:560})
    const rects = await page.locator('.room-topnav').evaluate(nav =>
      [...nav.querySelectorAll('button')].map(button => {
        const {left,right} = button.getBoundingClientRect()
        return {name:button.getAttribute('aria-label') || button.textContent, left, right}
      }).filter(one => one.right > one.left))
    for (let i=1;i<rects.length;i++) {
      assert.ok(rects[i].left >= rects[i-1].right, platform+' '+width+'px top navigation overlap: '+JSON.stringify(rects))
    }
    assert.ok(rects[0].left>=0 && rects.at(-1).right<=width, 'Header extends beyond the window')
    console.log(platform+' '+width+'px at 125%: brand ends at '+Math.round(rects[0].right)+', first link starts at '+Math.round(rects[1].left))
  }
  await page.setViewportSize({width:720,height:560})
  for(const name of ['Оформление','Плеер и текст','Медиатека','Звук и воспроизведение','Сервер','Приложение']){
    await tab(name).click()
    const overflowing=await page.getByRole('tabpanel').evaluate(el=>el.scrollWidth>el.clientWidth+1)
    assert.equal(overflowing,false,'Overflow '+name)
  }
  await tab('Оформление').click()
  await capture('compact')
  assert.deepEqual(errors,[])
  console.log('PASS '+platform+'/'+engine+': 6 settings pages; legacy profile, 3 palettes across modes and system changes, 4 independent accents, high contrast, personal style restore, preserved audio, keyboard tabs, 125% zoom, persisted after closing and relaunching the browser process on disk.')
} finally { await context.close(); await rm(profile,{recursive:true,force:true}) }
