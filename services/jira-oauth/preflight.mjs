import { randomBytes } from 'node:crypto'
import { pathToFileURL } from 'node:url'
import { callbackURL, publicConfig, requestedScopes } from './config.mjs'

function requireCheck(ok) {
  if (!ok) throw new Error('Jira OAuth preflight failed.')
}

// Probe the actual HTTPS proxy without following a redirect, granting access or contacting Jira.
export async function checkDeployment(config, send = fetch) {
  const callback = callbackURL(config.origin)
  const scopes = requestedScopes(config)
  const nonce = () => randomBytes(32).toString('base64url')
  const state = nonce()
  const request = async (path, init = {}) => {
    const response = await send(config.origin + path, { ...init, redirect: 'manual', signal: AbortSignal.timeout(12000) })
    await response.body?.cancel()
    requireCheck(response.headers.get('cache-control') === 'no-store')
    requireCheck(response.headers.get('referrer-policy') === 'no-referrer')
    return response
  }
  const start = await request('/authorize?' + new URLSearchParams({ state, challenge: nonce() }))
  requireCheck(start.status === 302)
  const link = new URL(start.headers.get('location'))
  const params = link.searchParams
  requireCheck(link.origin === 'https://auth.atlassian.com' && link.pathname === '/authorize' &&
    !link.username && !link.password && !link.hash && params.size === 7 &&
    params.get('audience') === 'api.atlassian.com' && params.get('response_type') === 'code' &&
    params.get('prompt') === 'consent' && params.get('client_id') && params.get('redirect_uri') === callback)
  const actual = params.get('scope')?.split(' ') ?? []
  requireCheck(actual.length === scopes.length && scopes.every(scope => actual.includes(scope)))
  const csrf = params.get('state')
  requireCheck(csrf && csrf !== state && /^[\w-]{43}$/.test(csrf))
  const cookies = start.headers.getSetCookie()
  requireCheck(cookies.length === 1)
  const [cookie, ...flags] = cookies[0].split(/;\s*/)
  requireCheck(cookie.startsWith('__Host-jira-' + csrf + '=') && cookie.split('=')[1] &&
    ['Secure', 'HttpOnly', 'SameSite=Lax', 'Path=/', 'Max-Age=600'].every(flag => flags.includes(flag)) &&
    !flags.some(flag => /^domain=/i.test(flag)))
  const path = '/callback?' + new URLSearchParams({ state: csrf, error: 'access_denied' })
  requireCheck((await request(path)).status === 400)
  const denied = await request(path, { headers: { cookie } })
  requireCheck(denied.status === 302 &&
    denied.headers.get('location') === 'tagwerk://jira/callback?state=' + state + '&error=denied')
  requireCheck((await request(path, { headers: { cookie } })).status === 400)
  for (const route of ['/exchange', '/refresh']) {
    const result = await request(route, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{}' })
    requireCheck(result.status === 400)
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    requireCheck(process.env.NODE_TLS_REJECT_UNAUTHORIZED !== '0')
    await checkDeployment(publicConfig(process.env))
    console.log('Jira OAuth HTTPS routes, callback and scope policy verified. No consent or token exchange attempted.')
  } catch {
    // Transport errors can contain callback parameters. Never print the exception.
    console.error('Jira OAuth preflight failed. Check HTTPS, proxy routes, callback and access policy.')
    process.exitCode = 1
  }
}
