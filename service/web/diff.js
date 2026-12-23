// Reads what `git diff` prints. The text comes from a model and from strangers, so nothing in it is trusted: a hunk is read
// by the line counts in its header, never by what a line looks like.
const MAX_LINES = 20000

/** git writes an unusual path as "a/caf\303\251.txt" */
export function unquote(path) {
  if (!path.startsWith('"')) return path.replace(/\t$/, '')
  const out = [], enc = new TextEncoder(), body = path.slice(1, path.lastIndexOf('"'))
  for (let i = 0; i < body.length; i++) {
    if (body[i] !== '\\') { const c = String.fromCodePoint(body.codePointAt(i)); out.push(...enc.encode(c)); i += c.length - 1; continue }
    const oct = /^[0-3][0-7]{2}/.exec(body.slice(i + 1, i + 4))
    if (oct) { out.push(parseInt(oct[0], 8)); i += 3 } else { i++; out.push(...enc.encode({ n: '\n', t: '\t', r: '\r' }[body[i]] ?? body[i] ?? '')) }
  }
  return new TextDecoder().decode(new Uint8Array(out))
}
const bare = p => { const s = unquote(p); return s === '/dev/null' ? null : s.replace(/^[ab]\//, '') }
const fresh = name => ({ name, old: null, kind: 'changed', binary: false, add: 0, del: 0, hunks: [] })

export function parseDiff(text) {
  const all = String(text ?? '').split('\n'), lines = all.slice(0, MAX_LINES), files = []
  let f = null
  for (let i = 0; i < lines.length; i++) {
    const l = lines[i]
    if (l.startsWith('diff --git ')) {
      const rest = l.slice(11), quoted = / ("b\/(?:[^"\\]|\\.)*")$/.exec(rest), at = rest.indexOf(' b/')
      files.push(f = fresh(quoted ? bare(quoted[1]) : at < 0 ? 'file' : rest.slice(at + 3)))
    } else if (l.startsWith('@@')) {
      const m = /^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@ ?(.*)$/.exec(l); if (!m) continue
      if (!f) files.push(f = fresh('file'))
      let a = +m[1], b = +m[3], left = +(m[2] ?? 1), right = +(m[4] ?? 1)
      const hunk = { head: m[5].trim(), lines: [] }
      while ((left > 0 || right > 0) && i + 1 < lines.length) {
        const s = lines[++i].replace(/\r$/, ''), t = s[0]
        if (t === '+') { hunk.lines.push({ t, n: b++, s: s.slice(1) }); right--; f.add++ }
        else if (t === '-') { hunk.lines.push({ t, n: a++, s: s.slice(1) }); left--; f.del++ }
        else if (t !== '\\') { hunk.lines.push({ t: ' ', n: b++, s: s.slice(1) }); a++; left--; right-- }
      }
      f.hunks.push(hunk)
    } else if (!f) continue
    else if (l.startsWith('new file')) f.kind = 'new'
    else if (l.startsWith('deleted file')) f.kind = 'deleted'
    else if (l.startsWith('rename from ')) { f.kind = 'renamed'; f.old = unquote(l.slice(12)) }
    else if (l.startsWith('rename to ')) f.name = unquote(l.slice(10))
    else if (l.startsWith('+++ ') || (l.startsWith('--- ') && f.kind === 'deleted')) f.name = bare(l.slice(4)) ?? f.name
    else if (l.startsWith('GIT binary patch') || l.startsWith('Binary files ')) f.binary = true
  }
  files.cut = all.length > MAX_LINES
  return files
}

const KEYS = new Set('and as async await break case catch class const continue def default defer del do elif else end enum except export extends extension false finally fn for foreach from func function go guard if impl implements import in inout interface is lambda let match module mut new nil none None not null or package pass private protected pub public raise require return self static struct super switch this throw throws trait true True false False try type typeof undefined unless until use using var void when where while with yield'.split(' '))
const PARTS = /((?<!:)\/\/.*|(?<=^|\s)#\s.*|\/\*.*?(?:\*\/|$)|<!--.*?(?:-->|$))|("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`(?:\\.|[^`\\])*`)|(\b\d[\w.]*)|([\p{L}_$][\p{L}\p{N}_$]*)|(\s+)|(.)/gu
const PROSE = /\.(md|markdown|txt|rst|csv|log)$/i
export const LONG = 600   // past this a line is shown plain, so no text can make the page slow

/** A line in parts: [[text, 'key' | 'str' | 'num' | 'com' | ''], ...] */
export function parts(line, name = '') {
  if (line.length > LONG) return [[line, '']]
  const prose = PROSE.test(name)
  return [...line.matchAll(PARTS)].map(m => [m[0], prose ? '' : m[1] ? 'com' : m[2] ? 'str' : m[3] ? 'num' : m[4] && KEYS.has(m[4]) ? 'key' : ''])
}

/** Which parts of two lines differ: two lists of true and false. null when the lines have little in common. */
export function changed(a, b) {
  if (a.length * b.length > 40000 || !a.length || !b.length) return null
  const w = b.length + 1, best = new Uint16Array((a.length + 1) * w)
  for (let i = a.length - 1; i >= 0; i--) for (let j = b.length - 1; j >= 0; j--) best[i * w + j] = a[i][0] === b[j][0] ? best[(i + 1) * w + j + 1] + 1 : Math.max(best[(i + 1) * w + j], best[i * w + j + 1])
  const x = a.map(() => true), y = b.map(() => true)
  for (let i = 0, j = 0; i < a.length && j < b.length;) if (a[i][0] === b[j][0]) { x[i++] = false; y[j++] = false } else if (best[(i + 1) * w + j] >= best[i * w + j + 1]) i++; else j++
  const share = (p, flags) => { let same = 0, size = 0; p.forEach(([t], i) => { const n = t.trim().length; size += n; if (!flags[i]) same += n }); return same / Math.max(1, size) }
  return Math.max(share(a, x), share(b, y)) > .35 ? [x, y] : null
}

/** Every line of a hunk with its parts, and the words that changed marked. */
export function shade(hunk, name) {
  const rows = hunk.lines.map(l => ({ ...l, parts: parts(l.s, name), marks: null }))
  for (let i = 0; i < rows.length;) {
    if (rows[i].t !== '-') { i++; continue }
    let d = i; while (rows[d]?.t === '-') d++
    let a = d; while (rows[a]?.t === '+') a++
    for (let k = 0; k < Math.min(d - i, a - d); k++) { const c = changed(rows[i + k].parts, rows[d + k].parts); if (c) { rows[i + k].marks = c[0]; rows[d + k].marks = c[1] } }
    i = a
  }
  return rows
}
