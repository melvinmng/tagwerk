import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { once } from 'node:events'
import { test } from 'node:test'
import { createJiraBroker } from './server.mjs'

const options = { origin: 'https://login.example.org', clientId: 'test-client', clientSecret: 'test-secret' }
const verifier = 'x'.repeat(43)
const state = 'y'.repeat(43)
const challenge = createHash('sha256').update(verifier).digest('base64url')

async function fixture(t) {
  let time = 0
  let response = { access_token: 'a', refresh_token: 'b', expires_in: 300, extra: 'internal' }
  const grants = []
  const server = createJiraBroker({
    ...options, now: () => time,
    fetchToken: async (target, request) => {
      assert.equal(target, 'https://auth.atlassian.com/oauth/token')
      grants.push(JSON.parse(request.body))
      return Response.json(response, { status: response.error ? 400 : 200 })
    }
  })
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  t.after(() => server.close())
  const base = 'http://127.0.0.1:' + server.address().port
  const get = (path, headers = {}) => fetch(base + path, { redirect: 'manual', headers })
  const post = (path, data) => fetch(base + path, {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(data)
  })
  const begin = async () => {
    const start = await get('/authorize?state=' + state + '&challenge=' + challenge)
    const cookie = start.headers.get('set-cookie').split(';')[0]
    const destination = new URL(start.headers.get('location'))
    assert.equal(destination.origin, 'https://auth.atlassian.com')
    assert.equal(destination.searchParams.get('redirect_uri'), options.origin + '/callback')
    assert.notEqual(destination.searchParams.get('state'), state)
    return { cookie, path: '/callback?code=example-code&state=' + destination.searchParams.get('state') }
  }
  return { begin, grants, get, post, pass: ms => { time += ms }, fail: error => { response = { error } } }
}

test('issuer, browser session, single-use ticket and verifier bind each exchange', async t => {
  const { get, post, grants, begin } = await fixture(t)
  const { path, cookie } = await begin()
  assert.equal((await get(path)).status, 400)
  const finish = await get(path, { cookie })
  assert.equal((await get(path, { cookie })).status, 400)
  const callback = new URL(finish.headers.get('location'))
  assert.equal(callback.protocol, 'tagwerk:')
  assert.equal(callback.host, 'jira')
  assert.equal(callback.searchParams.get('state'), state)
  assert.deepEqual([...callback.searchParams.keys()], ['state', 'ticket'])
  const ticket = callback.searchParams.get('ticket')
  assert.equal((await post('/exchange', { ticket, verifier: state })).status, 400)
  assert.equal(grants.length, 0)
  const result = await post('/exchange', { ticket, verifier })
  assert.equal(result.headers.get('cache-control'), 'no-store')
  assert.deepEqual(await result.json(), { access_token: 'a', refresh_token: 'b', expires_in: 300 })
  assert.equal(grants[0].code, 'example-code')
  assert.equal((await post('/exchange', { ticket, verifier })).status, 400)
  assert.equal(grants.length, 1)
})

test('expired attempts, expired tickets and refusals never yield tokens', async t => {
  const { begin, get, post, pass, grants } = await fixture(t)
  const first = await begin()
  pass(601000)
  assert.equal((await get(first.path, { cookie: first.cookie })).status, 400)
  const second = await begin()
  const finish = await get(second.path, { cookie: second.cookie })
  const ticket = new URL(finish.headers.get('location')).searchParams.get('ticket')
  pass(91000)
  assert.equal((await post('/exchange', { verifier, ticket })).status, 400)
  const denied = await begin()
  const rejection = await get(denied.path + '&error=denied', { cookie: denied.cookie })
  assert.equal(new URL(rejection.headers.get('location')).searchParams.has('ticket'), false)
  assert.deepEqual(grants, [])
})

test('refresh rotates tokens and distinguishes an expired grant from service errors', async t => {
  const { post, grants, fail } = await fixture(t)
  const refresh = () => post('/refresh', { refresh_token: 'previous', client_id: 'ignored' })
  assert.equal((await (await refresh()).json()).refresh_token, 'b')
  assert.equal(grants[0].grant_type, 'refresh_token')
  assert.equal(grants[0].client_id, options.clientId)
  fail('invalid_grant')
  assert.equal((await refresh()).status, 401)
  fail('invalid_client')
  assert.equal((await refresh()).status, 502)
})

test('conflicting callbacks and concurrent exchanges produce at most one grant', async t => {
  const { get, post, begin, grants } = await fixture(t)
  const { path, cookie } = await begin()
  assert.equal((await get(path + '&state=' + state, { cookie })).status, 400)
  assert.equal((await get(path + '&code=other', { cookie })).status, 400)
  const result = await get(path, { cookie })
  assert.equal(result.headers.get('referrer-policy'), 'no-referrer')
  const ticket = new URL(result.headers.get('location')).searchParams.get('ticket')
  const requests = await Promise.all([post('/exchange', { ticket, verifier }), post('/exchange', { ticket, verifier })])
  assert.deepEqual(requests.map(r => r.status).sort(), [200, 400])
  assert.equal(grants.length, 1)
})

test('rejects insecure origins and untrusted destinations', async t => {
  for (const origin of ['http://example.org', 'https://example.org/a', 'https://user@example.org', 'https://example.org:9000']) {
    assert.throws(() => createJiraBroker({ ...options, origin }))
  }
  const { get, post } = await fixture(t)
  assert.equal((await get('/authorize?state=bad&challenge=' + challenge)).status, 400)
  assert.equal((await post('/refresh?redirect=https://example.com', { refresh_token: 'bad' })).status, 404)
  assert.equal((await get('/authorize', { Origin: 'https://example.net' })).status, 403)
})
