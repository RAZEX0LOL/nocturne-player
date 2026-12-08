import { expect, test } from 'bun:test'
import { fullyPlayed, PlaybackTrace, recordVersion } from './playback-observations'

const ranges = (...pairs: [number, number][]): TimeRanges => ({
  length:pairs.length, start: index => pairs[index]![0], end: index => pairs[index]![1],
})

test('only an uninterrupted complete play verifies duration', () => {
  expect(fullyPlayed(ranges([0,40], [40.05,100]), 100)).toBe(true)
  expect(fullyPlayed(ranges([0,1],[98,100]), 100)).toBe(false)
  expect(fullyPlayed(ranges([1,100]),100)).toBe(false)
  expect(fullyPlayed(ranges([0,10]),Infinity)).toBe(false)
  const song = {id:'x', title:'x', size:600, duration:192}
  expect(recordVersion(song)).not.toBe(recordVersion({...song,size:601}))
  expect(recordVersion({id:'x',title:'x',duration:192})).toBeUndefined()
  expect(recordVersion({...song, changed:'a'})).not.toBe(recordVersion({...song, changed:'b'}))
})

test('sound report contains the previous 30 seconds with bounded event count', () => {
  let now=0
  const trace = new PlaybackTrace(() => now)
  trace.record('playing')
  now=31000
  trace.record('error',{mediaError:3})
  expect(trace.snapshot()).toEqual([{event:'error',secondsAgo:0,mediaError:3}])
  for(let i=0;i<200;i++) trace.record('waiting')
  expect(trace.snapshot().length).toBeLessThan(100)
})

test('connection guidance distinguishes an HTML page, missing path and an authentication failure', async () => {
  const {Credentials, NavidromeClient}=await import('./client')
  const responses: Record<string, Response> = {
    '/website':new Response('<html>Welcome</html>'),
    '/missing':new Response('',{status:404}),
    '/restricted':new Response('',{status:403}),
    '/wrong':Response.json({'subsonic-response':{status:'failed',error:{code:40}}}),
    '/navidrome':Response.json({'subsonic-response':{status:'ok'}}),
  }
  const server=Bun.serve({port:0, hostname:'127.0.0.1',fetch(req) {
    return responses[new URL(req.url).pathname.split('/rest/')[0]!]?.clone() ?? new Response('',{status:500})
  }})
  try {
    const client=(path:string)=>new NavidromeClient(new Credentials(server.url.origin+path,'test','test'))
    for(const path of ['/website','/missing']) await expect(client(path).ping()).rejects.toThrow(/path|пути/i)
    await expect(client('/restricted').ping()).rejects.toThrow(/access|доступ/i)
    await expect(client('/wrong').ping()).rejects.toThrow(/password|пароль/i)
    await client('/navidrome').ping()
  } finally {server.stop(true)}
})
