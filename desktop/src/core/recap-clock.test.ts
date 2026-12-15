import { expect, test } from 'bun:test'
import { RecapGrant, parseRecapResponse, recapTimeEndpoint } from './recap-clock'

const date = (utc: string) => Date.parse(utc + 'Z')
const tick = (elapsed: number, wall?: number) => ({elapsed, wall})

test('only December UTC can issue an in-memory grant, with 24 hours measured from request start', () => {
  for (const utc of ['2026-11-30T23:59:59', '2027-01-01T00:00:00']) {
    expect(RecapGrant.fromResponse(date(utc), tick(1000), tick(1100))).toBeUndefined()
  }
  const grant = RecapGrant.fromResponse(date('2026-12-01T00:00:00'), tick(1000), tick(1100))!
  expect(grant.year).toBe(2026)
  expect(grant.remaining(tick(1100))).toBe(86_399_900)
  expect(grant.remaining(tick(86_401_000))).toBe(0)
  expect(grant.remaining(tick(0))).toBe(0)
})

test('a late response cannot extend the grant beyond New Year; an interrupted browser clock expires it', () => {
  const nearEnd = date('2026-12-31T23:59:56')
  expect(RecapGrant.fromResponse(nearEnd, tick(0), tick(3001))).toBeUndefined()
  const grant = RecapGrant.fromResponse(nearEnd, tick(0, 0), tick(500, 500))!
  expect(grant.remaining(tick(2999, 2999))).toBe(1)
  expect(grant.remaining(tick(3000, 3000))).toBe(0)
  for (const wall of [86_400_000, -86_400_000]) expect(grant.remaining(tick(1000, wall))).toBe(0)
})

test('accepts a fresh 204 with a matching URL and canonical HTTP date only', () => {
  const url = new URL(recapTimeEndpoint + '?v=test')
  function response(headers: Record<string, string>, status = 204, href = url.href, redirected = false) {
    const result = new Response(null, {status, headers})
    Object.defineProperties(result, {url: {value: href}, redirected: {value: redirected}})
    return result
  }
  const valid = 'Tue, 01 Dec 2026 00:00:00 GMT'
  expect(parseRecapResponse(response({Date:valid,Age:'0'}),url)).toBe(date('2026-12-01T00:00:00'))
  for (const bad of [response({}), response({Date:valid},200), response({Date:valid, Age:'1'}), response({Date:valid, Age:'foo'}),
    response({Date:valid},204, url.href,true), response({Date:valid},204, recapTimeEndpoint),
    response({Date:'Mon, 01 Dec 2026 00:00:00 GMT'}), response({Date:'2026-12-01'})]) {
    expect(() => parseRecapResponse(bad, url)).toThrow()
  }
})
