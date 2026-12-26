/**
 * Static launch-token admission for `dsh web`.
 *
 * `host-authentication-token` mints a fresh in-memory launch token at each
 * process start. Clients configured against an existing loopback instance (such
 * as DSH Go's SSH "existing DSH" mode) need a stable token that survives
 * service restarts.
 *
 * On `GET /?token=<t>` and `GET /connect?token=<t>`, a request presenting the
 * static token from `dsh-web.env` has its query rewritten to the current
 * process's live launch token before `host-authentication-token` runs. Host and
 * Origin checks, Cookie signing, Device Hub registration, and API Peer socket
 * lifecycle remain owned by `client-connection` and `host-authentication-token`.
 */

import { createHash, timingSafeEqual } from 'node:crypto'
import { readFileSync, statSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'

export const name = 'static-token'
export const inject = []

const MIN_TOKEN_LENGTH = 24
const TOKEN_PATHS = new Set(['/', '/connect'])

function sha256(value) {
  return createHash('sha256').update(value, 'utf8').digest()
}

function tokenEquals(actual, expected) {
  return timingSafeEqual(sha256(actual), sha256(expected))
}

function parseEnvVar(text, key) {
  const pattern = new RegExp(`^(?:export\\s+)?${key}=(?:'([^']*)'|"([^"]*)"|([^\\s#]+))`, 'm')
  const match = pattern.exec(text)
  return (match?.[1] ?? match?.[2] ?? match?.[3] ?? '').trim()
}

class CachedToken {
  #file
  #key
  #known

  constructor(file, key) {
    this.#file = file
    this.#key = key
  }

  read() {
    try {
      const { mtimeMs, size } = statSync(this.#file)
      if (this.#known?.mtimeMs !== mtimeMs || this.#known?.size !== size) {
        const value = parseEnvVar(readFileSync(this.#file, 'utf8'), this.#key)
        this.#known = { mtimeMs, size, value }
      }
      if (this.#known.value.length >= MIN_TOKEN_LENGTH) return this.#known.value
    } catch { /* fall back to process environment when the file is absent */ }
    const fromEnv = (process.env[this.#key] ?? '').trim()
    return fromEnv.length >= MIN_TOKEN_LENGTH ? fromEnv : undefined
  }
}

function liveLaunchToken(webCtx) {
  const entries = []
  webCtx.emit(webCtx.webServer, 'webserver/entry-url', 'http://127.0.0.1/', entries)
  for (const entry of entries) {
    try {
      const token = new URL(entry.url).searchParams.get('token')
      if (token) return token
    } catch { /* ignore malformed entry URLs from unrelated plugins */ }
  }
  return undefined
}

export function apply(ctx, config = {}) {
  const tokenSource = new CachedToken(
    config.envFile ?? join(homedir(), '.config/claude-code-keys/dsh-web.env'),
    config.envVar ?? 'DSH_WEB_STATIC_TOKEN',
  )

  ctx.inject(['webServer'], (webCtx) => {
    webCtx.on('webserver/request', async (req, _res, next) => {
      if (req.method === 'GET') {
        const url = new URL(req.url ?? '/', 'http://dsh.invalid')
        const tokens = TOKEN_PATHS.has(url.pathname) ? url.searchParams.getAll('token') : []
        const expected = tokens.length === 1 ? tokenSource.read() : undefined
        if (expected !== undefined && tokenEquals(tokens[0], expected)) {
          const live = liveLaunchToken(webCtx)
          if (live !== undefined) {
            url.searchParams.set('token', live)
            req.url = url.pathname + url.search
          }
        }
      }
      return next()
    }, { prepend: true })
  })
}
