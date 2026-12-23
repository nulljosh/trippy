// The file tools, run inside the box as the box user: `node tools.mjs <name>` with JSON in and plain text out.
// A link that points out of the project only ever reaches the box's own throwaway files.
import fs from 'node:fs'
import path from 'node:path'
import { spawnSync } from 'node:child_process'

const REPO = '/work/repo', LINE = 400
const at = p => path.resolve(REPO, p || '.')
const show = p => { const r = path.relative(REPO, p); return r.startsWith('..') ? p : r || '.' }
class Say extends Error {}
const git = (...a) => spawnSync('git', a, { cwd: REPO, encoding: 'utf8', maxBuffer: 1 << 28 }).stdout ?? ''
const cut = l => l.length > LINE ? l.slice(0, LINE) + ` ...(${l.length - LINE} more characters)` : l
const text = p => {
  let s; try { s = fs.statSync(p) } catch { throw new Say(`There is no ${show(p)}.${near(p)}`) }
  if (s.isDirectory()) throw new Say(`${show(p)} is a folder. Use list.`)
  if (s.size > 5e6) throw new Say(`${show(p)} is ${s.size} bytes, too big to read. Search it instead.`)
  const b = fs.readFileSync(p)
  if (b.subarray(0, 8000).includes(0)) throw new Say(`${show(p)} is not a text file.`)
  return b.toString('utf8')
}
// A wrong path costs a whole extra turn, so name the files that were probably meant.
const near = p => {
  const n = path.basename(p).toLowerCase()
  const f = files().filter(f => path.basename(f).toLowerCase() === n).slice(0, 5)
  return f.length ? ` Did you mean ${f.join(' or ')}?` : ''
}
const files = () => git('ls-files', '-co', '--exclude-standard', '-z').split('\0').filter(Boolean)
const lineOf = (s, i) => s.slice(0, i).split('\n').length

const tools = {
  read({ path: p, from = 1, lines = 400 }) {
    const all = text(at(p)).split('\n')
    if (all.at(-1) === '') all.pop()
    if (from > all.length && all.length) throw new Say(`${p} has only ${all.length} lines.`)
    const out = []
    let size = 0, i = Math.max(1, from) - 1
    for (; i < all.length && out.length < lines && size < 40000; i++) { const l = `${i + 1}\t${cut(all[i])}`; size += l.length; out.push(l) }
    if (i < all.length) out.push(`(${all.length - i} more lines, read from ${i + 1})`)
    return out.join('\n') || '(empty file)'
  },
  search({ pattern, path: p, glob, context = 0, names = false, literal = false }) {
    const a = ['--no-config', '--color=never', '--no-heading', '--sort=path', '--hidden', '-g', '!.git', '--max-columns=300', '--max-columns-preview']
    a.push(...(names ? ['-l'] : ['-n']))
    if (context && !names) a.push('-C', String(Math.min(context, 10)))
    if (glob) a.push('-g', glob)
    if (literal) a.push('-F')
    const r = spawnSync('rg', [...a, '-e', pattern, '--', show(at(p))], { cwd: REPO, encoding: 'utf8', maxBuffer: 1 << 26, timeout: 30000 })
    if (r.status === 2 && !r.stdout) throw new Say(`The search failed: ${(r.stderr || 'too much output').trim().slice(0, 300)}`)
    const l = (r.stdout || '').split('\n').filter(Boolean).map(x => x.replace(/^\.\//, ''))
    if (!l.length) return 'Nothing found.'
    const out = []
    let size = 0
    for (const x of l) { if (out.length >= 150 || size > 16000) break; out.push(x); size += x.length }
    if (out.length < l.length) out.push(`(${l.length - out.length} more lines. Narrow the search with path or glob, or use names.)`)
    return out.join('\n')
  },
  list({ path: p = '.', glob }) {
    const root = show(at(p)), under = root === '.' ? '' : root + '/'
    let f = files().filter(x => x.startsWith(under))
    if (glob) f = f.filter(x => path.matchesGlob(x, glob) || path.matchesGlob(path.basename(x), glob))
    f.sort()
    if (!f.length) {
      // Installed packages and other ignored folders are not in git, but are sometimes worth a look.
      try { return fs.readdirSync(at(p), { withFileTypes: true }).slice(0, 300).map(e => e.name + (e.isDirectory() ? '/' : '')).join('\n') || '(empty)' } catch { throw new Say(`There is nothing at ${p}.${near(at(p))}`) }
    }
    if (f.length <= 200) return f.join('\n')
    // Too many to name: fold the deepest folders into counts until it fits.
    for (let depth = 6; depth > 0; depth--) {
      const m = new Map()
      for (const x of f) { const s = x.slice(under.length).split('/'); const k = s.length > depth ? under + s.slice(0, depth).join('/') + '/' : x; m.set(k, (m.get(k) || 0) + 1) }
      if (m.size <= 200 || depth === 1) return [...m].slice(0, 400).map(([k, n]) => k.endsWith('/') ? `${k} (${n} files)` : k).join('\n')
    }
  },
  edit({ path: p, old, new: now, all = false }) {
    const f = at(p); inside(f)
    const s = text(f), crlf = s.includes('\r\n') && !old.includes('\r\n')
    const a = crlf ? old.replaceAll('\n', '\r\n') : old, b = crlf ? now.replaceAll('\n', '\r\n') : now
    if (!a) throw new Say('old is empty. Use write to make a file.')
    if (a === b) throw new Say('old and new are the same.')
    const hits = []
    for (let i = s.indexOf(a); i >= 0; i = s.indexOf(a, i + a.length)) hits.push(i)
    if (!hits.length) {
      const first = old.split('\n').map(l => l.trim()).find(l => l.length > 3)
      const l = first ? s.split('\n').findIndex(x => x.includes(first)) + 1 : 0
      throw new Say(`That text is not in ${p}.${l ? ` Its first line is on line ${l}; the rest or the spaces differ. Read it again.` : ''}`)
    }
    if (hits.length > 1 && !all) throw new Say(`That text is in ${p} ${hits.length} times (lines ${hits.slice(0, 10).map(i => lineOf(s, i)).join(', ')}). Add lines around it, or set all.`)
    let out = '', last = 0
    for (const i of hits) { out += s.slice(last, i) + b; last = i + a.length }
    fs.writeFileSync(f, out + s.slice(last))
    return `Changed ${p} at line ${hits.map(i => lineOf(s, i)).join(', ')}.`
  },
  write({ path: p, content }) {
    const f = at(p); inside(f)
    const had = fs.existsSync(f)
    fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, content)
    return `${had ? 'Replaced' : 'Made'} ${p} (${content.split('\n').length} lines).`
  },
  // For the engine, not the model: puts files down, { path: base64 }.
  unpack({ root, files }) {
    for (const [p, b] of Object.entries(files)) {
      const f = path.resolve(root, p)
      if (!f.startsWith(root + '/')) throw new Say('bad path')
      fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, Buffer.from(b, 'base64'))
    }
    return 'ok'
  },
}
const inside = f => { if (!f.startsWith(REPO + '/') || f.startsWith(REPO + '/.git/')) throw new Say('Only files of the project can be changed.') }

let input = ''
for await (const d of process.stdin.setEncoding('utf8')) input += d
let ok = true, out
try { out = tools[process.argv[2]](JSON.parse(input)) }
catch (e) { ok = false; out = e instanceof Say ? e.message : `Failed: ${e.message}` }
fs.writeSync(1, JSON.stringify({ ok, out }))
