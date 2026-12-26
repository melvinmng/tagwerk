import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'

export function callbackURL(origin) {
  const host = /^https:\/\/[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)+$/
  if (typeof origin !== 'string' || !host.test(origin) || new URL(origin).origin !== origin) {
    throw new Error('Configure a dedicated HTTPS origin without a port, path or credentials.')
  }
  return origin + '/callback'
}

// Only the operator can opt into additional scopes. The authorize request cannot override this policy.
export function requestedScopes({ issueAccess = 'read', boardAccess = 'none' } = {}) {
  if (!['read', 'write'].includes(issueAccess) || !['none', 'read', 'configuration'].includes(boardAccess)) {
    throw new Error('Invalid Jira access policy.')
  }
  const scopes = ['read:jira-user', 'read:jira-work', 'offline_access']
  if (issueAccess === 'write') scopes.push('write:jira-work')
  if (boardAccess !== 'none') {
    scopes.push('read:board-scope:jira-software', 'read:project:jira', 'read:issue-details:jira')
  }
  if (boardAccess === 'configuration') scopes.push('read:board-scope.admin:jira-software')
  return scopes
}

export function publicConfig(env) {
  return { origin: env.JIRA_ORIGIN, issueAccess: env.JIRA_ISSUE_ACCESS, boardAccess: env.JIRA_BOARD_ACCESS }
}

export function serviceConfig(env, read = readFileSync, run = execFileSync) {
  function credential(key) {
    // User units may lack the host key needed for LoadCredentialEncrypted. The user-scoped
    // credentials service can decrypt directly into a pipe without a plaintext file or shell.
    if (env.JIRA_ENCRYPTED_DIR) {
      return run('/usr/bin/systemd-creds', [
        'decrypt', '--user', '--name=' + key, join(env.JIRA_ENCRYPTED_DIR, key + '.cred'), '-'
      ], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'], timeout: 5000, maxBuffer: 4096 }).trim()
    }
    if (!env.CREDENTIALS_DIRECTORY) return env[key]
    return read(join(env.CREDENTIALS_DIRECTORY, key), 'utf8').trim()
  }
  return { ...publicConfig(env), clientId: credential('JIRA_CLIENT_ID'), clientSecret: credential('JIRA_CLIENT_SECRET') }
}
