import { expect, test } from 'bun:test'
import { readFileSync } from 'node:fs'
import { yearSummary, countsForYear, elapsedListening, recapSeasonYear, type RecordedPlay, type ServerPlay } from './year-in-music'
import { fetchServerYear } from './server-history'

interface Scenario {
  year: number
  events: ServerPlay[]
  expected: { rankedIds: string[]; days: number; plays: number; monthLeaders: Record<string, string> }
}
const fixture = JSON.parse(readFileSync(new URL('../../../shared/cases/year-recap.json', import.meta.url), 'utf8')) as {cases: Scenario[]}
const scenario = fixture.cases[0]!
const { events, year, expected } = scenario
const catalog = new Map(events.map(item => [item.mediaFileId,{id:item.mediaFileId,title:'Same',artist:item.mediaFileId}]))
test('shared year and month rankings use play counts, latest play and independent song IDs', () => {
  const summary = yearSummary(year, 'test', [], events, catalog)
  expect(summary.ranked.map(item => item.song.id)).toEqual(expected.rankedIds)
  expect(summary.count).toBe(expected.plays)
  expect(summary.days).toBe(expected.days)
  expect(summary.seconds).toBe(0)
  expect(Object.fromEntries(summary.months.map(item => [item.month+1,item.top.song.id]))).toEqual(expected.monthLeaders)
})
test('overlapping server history matches only the counted play from the same account and second once', () => {
  const event = events[1]!
  const play: RecordedPlay = { scope:'test', song:catalog.get(event.mediaFileId)!, time:event.submissionTime*1000+456, seconds:20, counted:true, playId:'one' }
  const summary = yearSummary(year,'test',[play,play,{...play,scope:'other',playId:'private',seconds:99},
    {...play,scope:'on-device',song:{id:'local:1',title:'Same'},playId:'device',counted:false}],
    [event,event,{...event,id:912}],catalog)
  expect(summary.count).toBe(2)
  expect(summary.seconds).toBe(40)
  expect(summary.ranked[0]?.count).toBe(2)
})
test('artist of the month combines plays across that artist’s different tracks', () => {
  const songs = new Map([
    ['a', {id:'a', title:'Single', artist:'Solo'}],
    ['b', {id:'b', title:'First', artist:'Duo'}],
    ['c', {id:'c', title:'Second', artist:'Duo'}],
  ])
  const rows = ['a','a','b','b','c','a','c'].map((mediaFileId,id) => ({id, mediaFileId, submissionTime:events[1]!.submissionTime + id * 3600}))
  const recap = yearSummary(year, 'test', [], rows, songs)
  expect(recap.months[0]?.top.song.title).toBe('Single')
  expect(recap.months[0]?.artist).toBe('Duo')
})
test('a short recording adds real time but no qualified play or ranking', () => {
  const song = { id:'short', title:'Intro', duration:30 }
  const listen = { scope:'on-device', playId:'one', time:events[1]!.submissionTime * 1000, song, seconds:30, counted:countsForYear(30,30) }
  const summary = yearSummary(year,'on-device',[listen],[],new Map())
  expect(summary.seconds).toBe(30)
  expect(summary.ranked).toHaveLength(0)
  expect(countsForYear(32,16)).toBe(true)
  expect(countsForYear(600,239)).toBe(false)
  expect(countsForYear(600,240)).toBe(true)
})
test('elapsed listening excludes paused, stalled and skipped media and respects playback speed', () => {
  expect(elapsedListening(10,0,1)).toBe(0)
  expect(elapsedListening(.2,150,1)).toBe(.2)
  expect(elapsedListening(5,10,2)).toBe(5)
  expect(elapsedListening(500,3,1)).toBe(3)
  expect(elapsedListening(2,-50,1)).toBe(0)
})
test('recap opens each December from UTC midnight on the first through the last millisecond of the year', () => {
  for (const year of [2026, 2027]) {
    expect(recapSeasonYear(new Date(Date.UTC(year, 10, 30, 23, 59, 59, 999)))).toBeUndefined()
    expect(recapSeasonYear(new Date(Date.UTC(year, 11, 1)))).toBe(year)
    expect(recapSeasonYear(new Date(Date.UTC(year, 11, 31, 23, 59, 59, 999)))).toBe(year)
    expect(recapSeasonYear(new Date(Date.UTC(year + 1, 0, 1)))).toBeUndefined()
  }
})
test('Navidrome history is paginated, bounded to the selected year and keeps unknown deleted tracks', async () => {
  const pages:string[] = []
  const stamp=events[1]!.submissionTime
  const rows=Array.from({length:203},(_,id)=>({id,mediaFileId:id===202?'gone':'t0',submissionTime:stamp}))
  const result = await fetchServerYear(year,async path => {
    const query=new URL(path,'http://localhost').searchParams
    pages.push(query.get('_start')!)
    expect(+query.get('to')! + 1).toBe(new Date(year+1,0,1).getTime()/1000)
    return rows.slice(+query.get('_start')!, +query.get('_end')!)
  },async id=>catalog.get(id),new Map(),new AbortController().signal)
  expect(pages).toEqual(['0','200'])
  expect(result.events).toHaveLength(203)
  expect(result.songs).toHaveLength(1)
})
