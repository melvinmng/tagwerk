// Confidential half of Jira 3LO. Run one instance behind HTTPS. No credentials in redirects or access logs.
import { createServer } from 'node:http'
import { createHash, randomBytes } from 'node:crypto'
import { pathToFileURL } from 'node:url'
import { callbackURL, requestedScopes, serviceConfig } from './config.mjs'

const nonce = () => randomBytes(32).toString('base64url')
const valid = value => typeof value === 'string' && /^[\w-]{43}$/.test(value)

function redirect(response, location) {
  response.writeHead(302, { Location: String(location) })
  response.end()
}

function reply(response, status, data = {}) {
  response.writeHead(status, { 'Content-Type': 'application/json' })
  response.end(JSON.stringify(data))
}

async function bodyOf(request) {
  if (request.headers['content-type']?.split(';')[0] !== 'application/json') return null
  const parts = []
  let length = 0
  for await (const chunk of request) {
    length += chunk.length
    if (length > 16384) return null
    parts.push(chunk)
  }
  try {
    return JSON.parse(Buffer.concat(parts).toString('utf8'))
  } catch {
    return null
  }
}

export function createJiraBroker({ origin, clientId, clientSecret, boardAccess, issueAccess, fetchToken = fetch, now = Date.now }) {
  if (![clientId, clientSecret].every(value => typeof value === 'string' && value.length && !/\s/.test(value))) {
    throw new Error('Configure Jira OAuth credentials.')
  }
  const redirectURI = callbackURL(origin)
  const scopes = requestedScopes({ boardAccess, issueAccess })
  const attempts = new Map()
  const tickets = new Map()

  async function exchange(response, grant) {
    const upstream = await fetchToken('https://auth.atlassian.com/oauth/token', {
      method: 'POST', redirect: 'error', signal: AbortSignal.timeout(12000),
      headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
      body: JSON.stringify({ ...grant, client_id: clientId, client_secret: clientSecret })
    })
    if (upstream.status === 429) return reply(response, 429)
    const result = await upstream.json()
    if (!upstream.ok) return reply(response, result.error === 'invalid_grant' ? 401 : 502)
    const { access_token, refresh_token, expires_in } = result
    if (typeof access_token !== 'string' || !access_token || typeof refresh_token !== 'string' ||
        !refresh_token || !Number.isSafeInteger(expires_in) || expires_in < 1) return reply(response, 502)
    // Atlassian can report an older, broader grant for the same client. Bound app actions to this deployment.
    reply(response, 200, { access_token, refresh_token, expires_in, requested_scopes: scopes })
  }

  function expire() {
    const current = now()
    for (const entries of [attempts, tickets]) {
      for (const [key, entry] of entries) if (entry.expires <= current) entries.delete(key)
    }
  }

  async function handle(request, response) {
    response.setHeader('Cache-Control', 'no-store')
    response.setHeader('Referrer-Policy', 'no-referrer')
    response.setHeader('Content-Security-Policy', "default-src 'none'; frame-ancestors 'none'")
    response.setHeader('X-Content-Type-Options', 'nosniff')
    response.setHeader('Strict-Transport-Security', 'max-age=31536000')
    expire()
    const url = new URL(request.url, origin)
    if (url.origin !== origin || request.headers.origin) return reply(response, 403)
    const params = url.searchParams
    if (request.method === 'GET' && url.pathname === '/authorize') {
      const state = params.get('state')
      const challenge = params.get('challenge')
      if (params.size !== 2 || !valid(state) || !valid(challenge)) return reply(response, 400)
      if (attempts.size + tickets.size >= 4096) return reply(response, 429)
      const csrf = nonce()
      const binding = nonce()
      attempts.set(csrf, { state, challenge, binding, expires: now() + 600000 })
      response.setHeader('Set-Cookie',
        '__Host-jira-' + csrf + '=' + binding + '; Path=/; Max-Age=600; HttpOnly; Secure; SameSite=Lax')
      const authorize = new URL('https://auth.atlassian.com/authorize')
      authorize.search = new URLSearchParams({
        audience: 'api.atlassian.com', client_id: clientId, scope: scopes.join(' '),
        redirect_uri: redirectURI, state: csrf, response_type: 'code', prompt: 'consent'
      })
      return redirect(response, authorize)
    }
    if (request.method === 'GET' && url.pathname === '/callback') {
      const csrf = params.get('state')
      const entry = attempts.get(csrf)
      if (!entry || params.getAll('state').length !== 1 || params.getAll('code').length > 1 ||
          !request.headers.cookie?.split(/;\s*/).includes('__Host-jira-' + csrf + '=' + entry.binding)) {
        return reply(response, 400)
      }
      attempts.delete(csrf)
      response.setHeader('Set-Cookie',
        '__Host-jira-' + csrf + '=; Path=/; Max-Age=0; HttpOnly; Secure; SameSite=Lax')
      const callback = new URL('tagwerk://jira/callback')
      callback.searchParams.set('state', entry.state)
      const code = params.get('code')
      if (!code || params.has('error')) {
        callback.searchParams.set('error', 'denied')
      } else {
        const ticket = nonce()
        tickets.set(ticket, { challenge: entry.challenge, code, expires: now() + 90000 })
        callback.searchParams.set('ticket', ticket)
      }
      return redirect(response, callback)
    }
    if (request.method === 'POST' && !url.search) {
      const body = await bodyOf(request)
      if (url.pathname === '/exchange') {
        const ticket = tickets.get(body?.ticket)
        if (!ticket || !valid(body.verifier) ||
            createHash('sha256').update(body.verifier).digest('base64url') !== ticket.challenge) {
          return reply(response, 400)
        }
        // Consume before awaiting the upstream response to make a concurrent replay impossible.
        tickets.delete(body.ticket)
        return exchange(response, { grant_type: 'authorization_code', code: ticket.code, redirect_uri: redirectURI })
      }
      if (url.pathname === '/refresh') {
        if (typeof body?.refresh_token !== 'string' || !body.refresh_token) return reply(response, 400)
        return exchange(response, { grant_type: 'refresh_token', refresh_token: body.refresh_token })
      }
    }
    reply(response, 404)
  }

  const server = createServer((request, response) => {
    handle(request, response).catch(() => {
      if (!response.headersSent) reply(response, 502)
      else response.end()
    })
  })
  // Discard expired codes even during idle periods.
  const cleanup = setInterval(expire, 15000).unref()
  server.once('close', () => {
    clearInterval(cleanup)
    attempts.clear()
    tickets.clear()
  })
  return server
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    const port = Number(process.env.PORT ?? 8080)
    if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('Invalid port.')
    const broker = createJiraBroker(serviceConfig(process.env))
    broker.on('error', () => {
      console.error('Jira OAuth listener failed.')
      process.exitCode = 1
      broker.close()
    })
    broker.listen(port, '127.0.0.1')
  } catch {
    console.error('Check the Jira OAuth origin, access policy, credentials and port.')
    process.exitCode = 1
  }
}
