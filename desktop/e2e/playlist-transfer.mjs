import assert from 'node:assert/strict'
import { chromium } from 'playwright-core'

const browser=await chromium.launch({executablePath:process.env.CHROME})
const page=await browser.newPage({locale:'ru-RU'})
page.setDefaultTimeout(30000)
const title='Дорога'
const tracks=['Morning','Ночь'].map((title,i)=>({id:'local:'+i,path:'/local/'+title+'.wav',title,duration:1}))
const ids=[tracks[0].id,tracks[1].id,tracks[0].id]
let imported=false, exported
// Системные диалоги требуют выбора человеком. Файл того же формата читает Rust-тест на временном диске.
await page.exposeFunction('playlistCommand',(command,args)=>{
  if(command==='local_library') return {tracks:imported?tracks:[]}
  if(command==='downloads') return []
  if(command==='plugin:dialog|open') return '/selection/road.nocturneplaylist'
  if(command==='preview_playlist_package') return {name:title,tracks:3}
  if(command==='import_playlist_package') {imported=true;return {name:title,ids}}
  if(command==='export_playlist_package') {exported=args;return true}
  return null
})
await page.addInitScript(()=>{
  window.__TAURI_INTERNALS__={invoke:(cmd,args)=>window.playlistCommand(cmd,args),convertFileSrc:path=>location.origin+path,
    transformCallback:()=>1,metadata:{currentWindow:{label:'main'},currentWebview:{label:'main'}}}
})
const btn=name=>page.getByRole('button',{name,exact:true})
async function accept(){
  await btn('Импортировать плейлист').click()
  const modal=page.getByRole('dialog',{name:'Импортировать плейлист?'})
  await modal.getByText('«Дорога» · треков: 3.',{exact:false}).waitFor()
  await modal.getByRole('button',{name:'Импортировать',exact:true}).click()
  await page.getByRole('heading',{name:title,exact:true}).waitFor()
  assert.deepEqual(await page.locator('main [data-song-row]').evaluateAll(rows=>rows.map(row=>row.dataset.songId)),ids)
}
try{
  await page.goto(process.env.BASE??'http://localhost:1431')
  await btn('Начать без сервера').click()
  await btn('Добавить музыку').click()
  await accept()
  await btn('Экспортировать с файлами').click()
  await page.getByText('Плейлист экспортирован',{exact:true}).waitFor()
  assert.deepEqual(exported,{name:title,paths:[tracks[0].path,tracks[1].path,tracks[0].path]})
  await btn('Медиатека').click()
  await accept()
  const count=await page.evaluate(()=>Object.keys(JSON.parse(localStorage['nocturne.v2.localCollections.device']).data.lists).length)
  assert.equal(count,1)
  console.log('PASS library import, preview, export via playlist, repeated track order and idempotent reimport')
}finally{await browser.close()}
