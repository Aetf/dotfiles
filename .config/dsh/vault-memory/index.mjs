/**
 * Shared memory for dsh: the operator's rules and notes, read from and written
 * to the vault's own files.
 *
 * What a session sees:
 * - one system section per rule file, read live, so an edited rule reaches a
 *   running session as that file alone;
 * - the index of the notes as it was at the session's first step, and after
 *   that only what changed, as runtime context (`INDEX_DELTA_MAX` bounds it).
 *
 * What a write goes through: dsh's own file tools. A note under `memory/`
 * whose front matter other agents could not use is answered with an error that
 * says what to fix. Writes made by a shell command pass unchecked.
 *
 * `~/.config/claude/HOST.md` names this machine's profile and the vault, by
 * its imports. With the vault away, dsh runs and is told not to write.
 */

import { readFileSync, statSync } from 'node:fs'
import { homedir, hostname } from 'node:os'
import { basename, dirname, isAbsolute, join, relative, resolve, sep } from 'node:path'

export const name = 'vault-memory'
export const inject = ['systemPrompt', 'sandboxPolicy', 'tools']

/** Sorts these sections behind dsh's own, which change less often. */
const ORDER = 5000

/** Bytes of changes a session may carry before its index is sent whole again. */
const INDEX_DELTA_MAX = 4096

const INDEX = 'MEMORY.md'
const FRONT_MATTER = /^---[ \t]*\r?\n([\s\S]*?)^---[ \t]*(?:\r?\n|$)/m
const WRITERS = new Set(['write', 'edit'])

/** The limits the memory service holds a note to. */
const MAX_NAME = 100
const MAX_DESCRIPTION = 1000

function frontMatter(text) {
  const found = text.startsWith('---') ? FRONT_MATTER.exec(text) : null
  return found?.index === 0 ? found[1] : undefined
}

function withoutFrontMatter(text) {
  return frontMatter(text) === undefined ? text : text.replace(FRONT_MATTER, '')
}

/** A top-level scalar with its continuation lines folded, as written; undefined where the key is absent. */
function field(yaml, key) {
  const found = new RegExp(`^${key}:[ \\t]*(.*(?:\\r?\\n[ \\t]+.*)*)`, 'm').exec(yaml ?? '')
  return found?.[1].replace(/\s+/g, ' ').trim()
}

function unquoted(value) {
  return value?.replace(/^(["'])([\s\S]*)\1$/, '$2').replace(/^[>|][+-]? /, '')
}

function importsOf(file, text) {
  return [...text.matchAll(/^@(\S+)[ \t]*$/gm)]
    .map(([, path]) => path.startsWith('~/') ? join(homedir(), path.slice(2)) : resolve(dirname(file), path))
}

/** Files by path, read again only when their time or size moved. */
class Files {
  #known = new Map()

  read(path) {
    const { mtimeMs, size } = statSync(path)
    const known = this.#known.get(path)
    if (known?.mtimeMs === mtimeMs && known.size === size) return known.text
    const text = readFileSync(path, 'utf8')
    this.#known.set(path, { mtimeMs, size, text })
    return text
  }
}

class Vault {
  #files = new Files()

  constructor(hostFile, onDemand) {
    this.hostFile = hostFile
    this.onDemand = new Set(onDemand)
  }

  /** The `Claude/` directory of the vault. Throws where HOST.md or the vault is away. */
  root() {
    const global = importsOf(this.hostFile, this.#files.read(this.hostFile)).find(path => basename(path) === 'GLOBAL.md')
    if (global === undefined) throw new Error(`${this.hostFile} imports no GLOBAL.md`)
    statSync(global)
    return dirname(dirname(global))
  }

  /** The files a session gets whole, in order, and the rules it gets one line of. */
  rules() {
    const whole = [join(this.root(), 'agents', 'dsh.md')]
    const listed = []
    for (const path of importsOf(this.hostFile, this.#files.read(this.hostFile))) {
      whole.push(path)
      if (basename(path) !== 'GLOBAL.md') continue
      for (const rule of importsOf(path, this.#files.read(path)))
        (this.onDemand.has(basename(rule)) ? listed : whole).push(rule)
    }
    return { whole, listed }
  }

  rule(path) {
    const body = withoutFrontMatter(this.#files.read(path)).replace(/^@\S+[ \t]*(?:\r?\n|$)/gm, '').trim()
    return `（来自 ${path}）\n\n${body}`
  }

  onDemandRules() {
    const lines = this.rules().listed.map((path) => {
      const text = this.#files.read(path)
      const said = unquoted(field(frontMatter(text), 'description')) ?? /^#+[ \t]+(.+)$/m.exec(text)?.[1]
        ?? withoutFrontMatter(text).trim().split('\n')[0].replaceAll('*', '').slice(0, 120)
      return `- ${path} — ${said}`
    })
    return lines.length === 0 ? '' : `# 按需规则\n\n下面几篇规则同样适用，这里只列一行；做到相关的事之前先读全文。\n\n${lines.join('\n')}`
  }

  /** The index file's path, its text, and its entry lines by the file each one names. */
  index() {
    const path = join(this.root(), 'memory', INDEX)
    const text = this.#files.read(path)
    const entries = new Map()
    for (const line of text.split('\n')) {
      const file = /^- \[.*?\]\(([^)\s]+\.md)\)/.exec(line)?.[1]
      if (file !== undefined) entries.set(file, line)
    }
    return { path, text, entries }
  }
}

function wholeIndex({ path, text }) {
  return `（来自 ${path}；笔记在同一目录下，按文件名读）\n\n${text.trim()}`
}

function indexDelta(before, now) {
  const written = [...now.entries].filter(([file, line]) => before.entries.get(file) !== line).map(([, line]) => line)
  const gone = [...before.entries.keys()].filter(file => !now.entries.has(file)).map(file => `- ${file}`)
  return [
    written.length > 0 && `新增或改写的索引行：\n${written.join('\n')}`,
    gone.length > 0 && `已从索引里去掉：\n${gone.join('\n')}`,
  ].filter(Boolean).join('\n\n')
}

/** What tells one version of a file from the next; undefined where there is none. */
function version(path) {
  try {
    const { mtimeMs, size } = statSync(path)
    return `${mtimeMs}:${size}`
  } catch { return undefined }
}

/** What other agents could not use in a note's front matter, or undefined. */
function fault(text, source) {
  const yaml = frontMatter(text)
  if (yaml === undefined) return '笔记开头要有 YAML frontmatter（--- 包起来），至少含 name、description、source。'
  for (const [key, longest] of [['name', MAX_NAME], ['description', MAX_DESCRIPTION]]) {
    const value = field(yaml, key)
    if (!value) return `frontmatter 缺 \`${key}\`。`
    if (unquoted(value).length > longest) return `frontmatter 的 \`${key}\` 超过 ${longest} 个字符。`
    if (!/^["'>|]/.test(value) && (/: |\s#|:$/.test(value) || /^[[\]{}&*!%@`,#?-]/.test(value)))
      return `frontmatter 的 \`${key}\` 含有 YAML 的特殊字符，要用引号包起来。`
  }
  if (unquoted(field(yaml, 'source')) !== source) return `frontmatter 顶层要有一行 \`source: ${source}\`，标明最后是谁写的；已有 source 就改成它。`
  return undefined
}

export function apply(ctx, config = {}) {
  const vault = new Vault(config.hostFile ?? join(homedir(), '.config/claude/HOST.md'), config.onDemand ?? [])
  const source = `dsh@${hostname()}`
  /** Per session: the index it was given, and the vault files it has seen, each with its version. */
  const sessions = new WeakMap()
  const granted = new WeakSet()
  /** The vault file each file-tool call touched, by its execution. */
  const touched = new WeakMap()

  const stateOf = (session) => {
    if (!sessions.has(session)) sessions.set(session, { index: undefined, seen: new Map() })
    return sessions.get(session)
  }

  /** Text that stays as it last was while the vault cannot be read. */
  const steady = (compute) => {
    let last = ''
    return (context) => {
      try { last = compute(context) } catch { /* the runtime context says the vault is away */ }
      return last
    }
  }

  const sections = new Map()
  /** Give every whole rule file a section, and end those of files no longer imported. */
  const syncRules = () => {
    let whole
    try { whole = vault.rules().whole } catch { return }
    for (const [path, dispose] of sections) {
      if (whole.includes(path)) continue
      dispose()
      sections.delete(path)
    }
    whole.forEach((path, position) => {
      if (sections.has(path)) return
      sections.set(path, ctx.systemPrompt.section({
        name: `vault-memory:${path}`,
        order: ORDER + position,
        text: steady(() => vault.rule(path)),
        interpolate: false,
        replacement: `${path} 已更新，以下全文取代之前的版本。`,
        retirement: `${path} 里的规则不再适用。`,
      }))
    })
  }
  syncRules()
  ctx.on('session/event', (_session, event) => { if (event.type === 'turn/start') syncRules() })

  ctx.systemPrompt.section({
    name: 'vault-memory:on-demand',
    order: ORDER + 800,
    text: steady(() => vault.onDemandRules()),
    interpolate: false,
    replacement: '按需规则的清单已更新，取代之前的版本。',
    retirement: '按需规则的清单不再适用。',
  })

  ctx.systemPrompt.section({
    name: 'vault-memory:index',
    order: ORDER + 900,
    text: (() => {
      const unowned = steady(() => wholeIndex(vault.index()))
      return ({ session }) => {
        if (session === undefined) return unowned({})
        const state = stateOf(session)
        try {
          const now = vault.index()
          if (state.index === undefined || Buffer.byteLength(indexDelta(state.index, now)) > INDEX_DELTA_MAX) state.index = now
        } catch { /* the runtime context says the vault is away */ }
        return state.index === undefined ? '' : wholeIndex(state.index)
      }
    })(),
    interpolate: false,
    replacement: '共享记忆的索引已更新，以下全文取代之前的版本。',
    retirement: '共享记忆的索引不再适用。',
  })

  ctx.systemPrompt.context({
    name: 'vault-memory:changes',
    order: ORDER,
    interpolate: false,
    text: ({ session }) => {
      let now
      try { now = vault.index() } catch (error) {
        return `# 共享记忆不可用\n\nvault 读不到（${error.message}）。不要写记忆，也不要自己建它的目录；告诉用户 vault 不在。`
      }
      if (session === undefined) return ''
      const { index, seen } = stateOf(session)
      const changed = [...seen].filter(([path, known]) => ![known, undefined].includes(version(path))).map(([path]) => `- ${path}`)
      const body = [
        index !== undefined && indexDelta(index, now),
        changed.length > 0 && `你读过之后又被改动的文件，再用之前重读：\n${changed.join('\n')}`,
      ].filter(Boolean).join('\n\n')
      return body && `# 共享记忆的变化（相对于系统提示里的索引）\n\n${body}`
    },
  })

  /** Whether an absolute path is under the vault's `Claude/`. */
  const inVault = (path) => {
    try {
      const under = relative(vault.root(), path)
      return under !== '' && under !== '..' && !under.startsWith(`..${sep}`) && !isAbsolute(under)
    } catch { return false }
  }

  // A listener that throws here would turn a finished write into an error, so
  // everything in it is allowed to come to nothing.
  ctx.on('fs/observed', (target, observation, actor) => {
    const session = actor?.agent?.session
    const path = [target.displayPath, String(target.targetKey)].find(isAbsolute)
    if (session === undefined || path === undefined || !inVault(path)) return
    touched.set(actor, path)
    const { seen } = stateOf(session)
    if (observation.kind === 'present') seen.set(path, version(path))
    else seen.delete(path)
  })

  ctx.on('tools/pre-execute', async (exec, next) => {
    const session = exec.agent?.session
    if (session !== undefined && !granted.has(session)) {
      try {
        ctx.sandboxPolicy.registerWritableRoot(session, vault.root())
        granted.add(session)
      } catch { /* the vault is away; asked again at the next call */ }
    }
    return next()
  })

  ctx.on('tools/post-execute', async (exec, result, next) => {
    const decision = await next()
    const path = touched.get(exec)
    if (decision.kind !== 'accept' || result.isError || !WRITERS.has(exec.name) || path === undefined) return decision
    if (basename(dirname(path)) !== 'memory' || basename(path) === INDEX || !path.endsWith('.md')) return decision
    const wrong = fault(readFileSync(path, 'utf8'), source)
    if (wrong === undefined) return decision
    return { kind: 'block', feedback: [{ type: 'text', text: `记忆格式不合格：${wrong}文件已经写到磁盘上，用 edit 改对。` }] }
  })
}
