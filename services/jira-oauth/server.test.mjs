import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { once } from 'node:events'
import { test } from 'node:test'
import { createJiraBroker } from './server.mjs'
import { requestedScopes, serviceConfig } from './config.mjs'
import { checkDeployment } from './preflight.mjs'

const options = { origin: 'https://login.example.org', clientId: 'test-client', clientSecret: 'test-secret' }
const verifier = 'x'.repeat(43)
const state = 'y'.repeat(43)
const challenge = createHash('sha256').update(verifier).digest('base64url')

async function fixture(t, policy = {}) {
  let time = 0
  let response = { access_token: 'a', refresh_token: 'b', expires_in: 300, extra: 'internal' }
  const grants = []
  const server = createJiraBroker({
    ...options, ...policy, now: () => time,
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
  const begin = async ({ clientState = state, proof = challenge, code = 'example-code' } = {}) => {
    const start = await get('/authorize?state=' + clientState + '&challenge=' + proof)
    const cookie = start.headers.get('set-cookie').split(';')[0]
    const destination = new URL(start.headers.get('location'))
    assert.equal(destination.origin, 'https://auth.atlassian.com')
    assert.equal(destination.searchParams.get('redirect_uri'), options.origin + '/callback')
    assert.notEqual(destination.searchParams.get('state'), clientState)
    return { cookie, path: '/callback?code=' + code + '&state=' + destination.searchParams.get('state') }
  }
  const proxy = (url, init) => {
    assert.equal(new URL(url).origin, options.origin)
    assert.equal(init.redirect, 'manual')
    return fetch(base + url.slice(options.origin.length), init)
  }
  return { begin, grants, get, post, proxy, pass: ms => { time += ms }, fail: error => { response = { error } } }
}

test('only the configured policy selects write and board scopes', async t => {
  const core = ['read:jira-user', 'read:jira-work', 'offline_access']
  assert.deepEqual(requestedScopes(), core)
  const boards = [...core, 'read:board-scope:jira-software', 'read:project:jira', 'read:issue-details:jira']
  assert.deepEqual(requestedScopes({ boardAccess: 'read' }), boards)
  assert.deepEqual(requestedScopes({ boardAccess: 'configuration' }), [...boards, 'read:board-scope.admin:jira-software'])
  assert.deepEqual(requestedScopes({ issueAccess: 'write' }), [...core, 'write:jira-work'])
  assert.throws(() => createJiraBroker({ ...options, issueAccess: 'admin' }))
  assert.throws(() => createJiraBroker({ ...options, boardAccess: 'all' }))
  const { get } = await fixture(t)
  assert.equal((await get('/authorize?state=' + state + '&challenge=' + challenge + '&scope=write:jira-work')).status, 400)
})

test('service credentials can be supplied as private runtime files without environment secrets', () => {
  const files = { '/private/JIRA_CLIENT_ID': 'test-client\n', '/private/JIRA_CLIENT_SECRET': 'test-secret\n' }
  const env = { JIRA_ORIGIN: options.origin, CREDENTIALS_DIRECTORY: '/private', JIRA_BOARD_ACCESS: 'read' }
  const config = serviceConfig(env, path => files[path])
  assert.equal(config.clientId, options.clientId)
  assert.equal(config.clientSecret, options.clientSecret)
  assert.equal(config.boardAccess, 'read')
  assert.throws(() => createJiraBroker({ ...config, clientSecret: ' ' }))
  assert.throws(() => serviceConfig(env, () => { throw new Error('Unavailable') }))
})

test('encrypted user credentials go directly into private pipes and fail closed', () => {
  const env = { JIRA_ORIGIN: options.origin, JIRA_ENCRYPTED_DIR: '/private', JIRA_CLIENT_SECRET: 'ignored' }
  const seen = []
  const config = serviceConfig(env, undefined, (binary, args, settings) => {
    assert.equal(binary, '/usr/bin/systemd-creds')
    assert.deepEqual(settings.stdio, ['ignore', 'pipe', 'ignore'])
    const key = args[2].slice('--name='.length)
    assert.deepEqual(args, ['decrypt', '--user', '--name=' + key, '/private/' + key + '.cred', '-'])
    seen.push(key)
    return key === 'JIRA_CLIENT_ID' ? options.clientId : options.clientSecret
  })
  assert.deepEqual(seen, ['JIRA_CLIENT_ID', 'JIRA_CLIENT_SECRET'])
  assert.equal(config.clientSecret, options.clientSecret)
  assert.throws(() => serviceConfig(env, undefined, () => { throw new Error('Denied') }))
})

test('deployment checks cover consent denial and both POST routes without a provider request', async t => {
  for (const policy of [{}, { boardAccess: 'read' }, { boardAccess: 'configuration', issueAccess: 'write' }]) {
    const { proxy, grants } = await fixture(t, policy)
    await checkDeployment({ origin: options.origin, ...policy }, proxy)
    assert.deepEqual(grants, [])
  }
})

test('deployment checks reject a broader grant, broken forwarding and insecure origins', async t => {
  const { proxy, grants } = await fixture(t, { issueAccess: 'write' })
  await assert.rejects(checkDeployment({ origin: options.origin }, proxy))
  await assert.rejects(checkDeployment({ origin: 'http://example.org' }, proxy))
  for (const header of ['set-cookie', 'referrer-policy', 'cache-control', 'location']) {
    await assert.rejects(checkDeployment({ origin: options.origin, issueAccess: 'write' }, async (url, init) => {
      const current = await proxy(url, init)
      const response = new Response(null, { status: current.status, headers: current.headers })
      response.headers.delete(header)
      return response
    }))
  }
  assert.deepEqual(grants, [])
})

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
  assert.deepEqual(await result.json(), {
    access_token: 'a', refresh_token: 'b', expires_in: 300, requested_scopes: requestedScopes()
  })
  assert.equal(grants[0].code, 'example-code')
  assert.equal((await post('/exchange', { ticket, verifier })).status, 400)
  assert.equal(grants.length, 1)
})

test('two users can sign in concurrently without sharing browser state, codes or tickets', async t => {
  const { get, post, grants, begin } = await fixture(t)
  const otherVerifier = 'z'.repeat(43)
  const otherState = 's'.repeat(43)
  const [a, b] = await Promise.all([
    begin(), begin({ clientState: otherState, proof: createHash('sha256').update(otherVerifier).digest('base64url'), code: 'other-code' })
  ])
  assert.notEqual(a.cookie, b.cookie)
  assert.equal((await get(a.path, { cookie: b.cookie })).status, 400)
  assert.equal((await get(b.path, { cookie: a.cookie })).status, 400)
  const finish = async ({ path, cookie }) => new URL((await get(path, { cookie })).headers.get('location')).searchParams
  const [first, second] = await Promise.all([finish(a), finish(b)])
  assert.equal(first.get('state'), state)
  assert.equal(second.get('state'), otherState)
  const ticketA = first.get('ticket')
  const ticketB = second.get('ticket')
  assert.notEqual(ticketA, ticketB)
  assert.equal((await post('/exchange', { ticket: ticketB, verifier })).status, 400)
  assert.equal((await post('/exchange', { ticket: ticketA, verifier: otherVerifier })).status, 400)
  assert.equal(grants.length, 0)
  assert.equal((await post('/exchange', { ticket: ticketB, verifier: otherVerifier })).status, 200)
  assert.equal((await post('/exchange', { ticket: ticketA, verifier })).status, 200)
  assert.deepEqual(grants.map(grant => grant.code), ['other-code', 'example-code'])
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
  const first = await (await refresh()).json()
  assert.equal(first.refresh_token, 'b')
  assert.deepEqual(first.requested_scopes, requestedScopes())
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
