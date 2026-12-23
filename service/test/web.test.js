// The web app: the words, the sorting, the diff reader, and the rules a page must keep so that text from strangers stays text.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readdirSync, readFileSync, existsSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { safeUrl, clean } from '../web/dom.js'
import * as w from '../web/words.js'
import { parseDiff, unquote, parts, changed, shade } from '../web/diff.js'

const WEB = join(dirname(fileURLToPath(import.meta.url)), '../web'), read = f => readFileSync(join(WEB, f), 'utf8'), files = readdirSync(WEB)
const NOW = Date.parse('2026-12-23T12:00:00Z'), H = 36e5, at = h => new Date(NOW - h * H).toISOString()

test('no page has a script or style in it, and nothing comes from another site', () => {
  for (const f of files.filter(f => f.endsWith('.html'))) {
    const s = read(f)
    assert.doesNotMatch(s, /<style|\sstyle=|\son\w+=|javascript:/i, f)
    for (const [tag] of s.matchAll(/<script[^>]*>/g)) assert.match(tag, /src="\/[\w-]+\.js"/, f)
    for (const [, url] of s.matchAll(/<(?:script|link|img)[^>]*(?:src|href)="([^"]+)"/g)) { assert.match(url, /^\/[\w-]+\.\w+$/, f); assert.ok(existsSync(join(WEB, url)), url) }
  }
  for (const f of files.filter(f => f.endsWith('.css'))) assert.doesNotMatch(read(f), /@import|url\(/, f)
})
test('no code reads text as HTML', () => {
  for (const f of files.filter(f => f.endsWith('.js'))) assert.doesNotMatch(read(f), /\.innerHTML|\.outerHTML|insertAdjacentHTML|document\.write|DOMParser|createContextualFragment|\beval\(|new Function|setAttribute\('style/, f)
})
test('every module a page asks for is there', () => {
  for (const f of files.filter(f => f.endsWith('.js'))) for (const [, from] of read(f).matchAll(/from '\.\/([^']+)'/g)) assert.ok(files.includes(from), `${f} asks for ${from}`)
})
test('the colours are the brand kit', () => assert.equal(read('tokens.css'), readFileSync(join(WEB, '../../brand/tokens.css'), 'utf8')))
test('people are told where their code goes before they connect', () => {
  const s = read('index.html'), before = s.slice(0, s.indexOf('/auth/github'))
  assert.match(before, /sent to Anthropic&rsquo;s Claude.*30 days/); assert.match(before, /close but then use anyway counts as merged/)
})

test('links: only the web, mail and our own pages', () => {
  for (const bad of ['javascript:alert(1)', 'JaVaScRiPt:alert(1)', ' javascript:alert(1)', 'java\nscript:alert(1)', 'data:text/html,x', '//evil.example', '/\\evil.example', '/\t/evil.example', '', null, 'vbscript:x', 'blob:https://x/y']) assert.equal(safeUrl(bad), null, String(bad))
  for (const good of ['/app', '#main', 'https://github.com/a/b', 'mailto:a@b.c']) assert.equal(safeUrl(good), good)
  assert.equal(w.issueUrl('a/b', 3), 'https://github.com/a/b/issues/3'); assert.equal(w.issueUrl('a/b/../c', 3), null); assert.equal(w.issueUrl('a/b', '3?x'), null)
})
test('letters that hide or flip text are taken out of names', () => {
  assert.equal(clean('invoice\u202egpj.exe\u0000\u200b'), 'invoicegpj.exe'); assert.equal(clean('José 👩‍🚀\nnext'), 'José 👩‍🚀\nnext'); assert.equal(clean(null), '')
})

test('money and time in words', () => {
  assert.equal(w.money(500), '$5'); assert.equal(w.money(1250), '$12.50'); assert.equal(w.money(100000), '$1,000')
  assert.deepEqual(['50', '$50', '1,000', '12.5', ' 7 '].map(w.cents), [5000, 5000, 100000, 1250, 700])
  for (const bad of ['', 'abc', '-5', '5.123', '1,00', '1e3', '99999999']) assert.equal(w.cents(bad), null, bad)
  assert.deepEqual(w.ago(at(50), NOW), ['2d', '2 days ago']); assert.deepEqual(w.ago('junk', NOW), ['', ''])
  assert.equal(w.clock(195), '3:15'); assert.equal(w.clock(3700), '1:01:40'); assert.equal(w.took(3700), '1 hour 2 minutes'); assert.equal(w.plural(2, 'fix'), '2 fixes'); assert.equal(w.plural(1, 'fix'), '1 fix')
  assert.equal(w.monthName('2026-12'), 'December 2026'); assert.equal(w.monthName('x'), '')
})
test('the clock starts when work starts, not while it waits in line', () => {
  assert.equal(w.since({ events: [{ kind: 'queued', created: at(5) }, { kind: 'step', created: at(1) }] }, NOW), 3600)
  assert.equal(w.since({ events: [{ kind: 'queued', created: at(5) }] }, NOW), null)
})

test('what a fix costs', () => {
  const c = (state, more) => ({ state: 'merged', charge: { cents: 500, state, due: at(-24), ...more } })
  assert.match(w.price({ state: 'open' }, 500, NOW), /^\$5 if you merge it\. Free if you close it and do not use it\.$/)
  assert.match(w.price(c('waiting'), 500, NOW), /^\$5, final on December 2\d\.$/)
  assert.match(w.price(c('dropped'), 500, NOW), /pay nothing/); assert.match(w.price(c('dropped', { waived: true }), 500, NOW), /^Free/)
  assert.equal(w.price({ state: 'closed' }, 500), 'No charge.'); assert.match(w.price({ ...c('waiting'), state: 'closed' }, 500, NOW), /same change was then used/)
  assert.equal(w.chargeWords({ cents: 500, state: 'dropped', waived: true })[0], 'Free, over your limit')
})
test('which buttons a fix has', () => {
  const on = (job) => Object.entries(w.may(job, NOW)).filter(([, v]) => v).map(([k]) => k).join()
  assert.equal(on({ state: 'working' }), 'stop'); assert.equal(on({ state: 'open' }), 'merge,close'); assert.equal(on({ state: 'failed' }), 'retry'); assert.equal(on({ state: 'done' }), '')
  assert.equal(on({ state: 'merged', merged: at(24), charge: { state: 'waiting' } }), 'takeback'); assert.equal(on({ state: 'merged', merged: at(24 * 15), charge: { state: 'waiting' } }), ''); assert.equal(on({ state: 'merged', merged: at(1), charge: { state: 'dropped' } }), '')
})
test('an issue is in one list only, and a stranger is never in the waiting one', () => {
  const j = (id, number, state) => ({ id, repo: 'a/b', number, state, created: at(1) }), i = (number, more) => ({ repo: 'a/b', number, trusted: true, approved: false, job: null, ...more })
  const p = w.piles([i(1), i(2, { trusted: false }), i(3, { trusted: false, approved: true }), i(4, { job: { id: 'x' } }), i(5)], [j('n', 5, 'open'), j('o', 5, 'closed'), j('m', 6, 'merged'), j('q', 7, 'queued'), j('w', 8, 'working'), j('f', 9, 'failed')])
  assert.deepEqual(p.waiting.map(x => x.number), [1, 3]); assert.deepEqual(p.strangers.map(x => x.number), [2]); assert.deepEqual(p.ready.map(x => x.id), ['n']); assert.deepEqual(p.done.map(x => x.id), ['m']); assert.deepEqual(p.now.map(x => x.id), ['w', 'q']); assert.deepEqual(p.stuck.map(x => x.id), ['f'])
})
test('why nothing starts, and the one way out', () => {
  const me = (more, left = 5000) => ({ limit: 5000, price: 500, used: { left }, card: true, blocked: null, ...more })
  assert.equal(w.blocked(me()), null)
  assert.equal(w.blocked(me({}, 400)).by, 'limit'); assert.match(w.blocked(me({ limit: 0 }, 0)).why, /until you set/)
  assert.equal(w.blocked(me({ blocked: 'Your monthly limit of $50 is taken: $15 in fixes that are still open.' }, 0), 2).by, 'limit')
  assert.equal(w.blocked(me({ card: false, blocked: 'The first 3 fixes need no card. Add one to go on.' })).by, 'card')
  assert.equal(w.blocked(me({ blocked: 'The last bill could not be paid, so nothing new starts. Update the card to go on.' })).by, 'card')
  assert.equal(w.blocked(me({ blocked: '3 pull requests are open. Merge or close one to go on.' }), 3).by, 'open'); assert.equal(w.blocked(me({ blocked: 'Merge a fix that is open, or wait.' }), 0).by, null)
})
test('tests in words: one bad run is a bad result', () => {
  assert.equal(w.testWords(null), null)
  const t = w.testWords({ command: 'npm test', before: { ok: false, passed: 2, failed: 1 }, after: [{ ok: true, passed: 3, failed: 0 }, { ok: false, passed: 2, failed: 1 }], proof: true })
  assert.deepEqual(t.before, [false, '1 failed, 2 passed']); assert.deepEqual(t.after, [false, '1 failed, 2 passed']); assert.equal(t.runs, 2)
})

test('a diff is read by its counts, so a line cannot pretend to be a header', () => {
  const [f, ...rest] = parseDiff('diff --git a/x.js b/x.js\n--- a/x.js\n+++ b/x.js\n@@ -1,3 +1,3 @@ f() {\n one\n--- a/fake\n+++ b/fake\n+@@ -1 +1 @@\n-two\n\\ No newline at end of file\n')
  assert.equal(rest.length, 0); assert.equal(f.name, 'x.js'); assert.deepEqual([f.add, f.del], [2, 2]); assert.equal(f.hunks[0].head, 'f() {')
  assert.deepEqual(f.hunks[0].lines.map(l => [l.t, l.n, l.s]), [[' ', 1, 'one'], ['-', 2, '-- a/fake'], ['+', 2, '++ b/fake'], ['+', 3, '@@ -1 +1 @@'], ['-', 3, 'two']])
})
test('new, deleted, renamed, binary and oddly named files', () => {
  const f = parseDiff('diff --git a/n b/n\nnew file mode 100644\n--- /dev/null\n+++ b/n\n@@ -0,0 +1 @@\n+hi\ndiff --git a/d b/d\ndeleted file mode 100644\n--- a/d\n+++ /dev/null\n@@ -1 +0,0 @@\n-bye\ndiff --git a/o b/p q\nsimilarity index 100%\nrename from o\nrename to p q\ndiff --git a/i.png b/i.png\nGIT binary patch\nliteral 0\n\ndiff --git "a/caf\\303\\251" "b/caf\\303\\251"\n')
  assert.deepEqual(f.map(x => [x.name, x.kind, x.binary]), [['n', 'new', false], ['d', 'deleted', false], ['p q', 'renamed', false], ['i.png', 'changed', true], ['café', 'changed', false]])
  assert.equal(unquote('"a\\tb\\"c"'), 'a\tb"c'); assert.deepEqual([...parseDiff(null)], []); assert.deepEqual([...parseDiff('not a diff\n@@ nor this')], [])
})
test('words that changed are marked, and no letter is lost', () => {
  const a = '    .frame(height: 420)', b = '    .frame(maxHeight: .infinity)', [x, y] = changed(parts(a), parts(b))
  assert.equal(parts(a).map(p => p[0]).join(''), a); assert.deepEqual(parts(a).filter((_, i) => x[i]).map(p => p[0]), ['height', '420']); assert.ok(y.some(Boolean))
  assert.equal(changed(parts('return total'), parts('import { x } from "y"')), null)
  assert.deepEqual(parts('let a = "//x" // y').map(p => p[1]).filter(Boolean), ['key', 'str', 'com'])
  const rows = shade({ lines: [{ t: '-', n: 1, s: 'const a = 1' }, { t: '+', n: 1, s: 'const a = 2' }] }, 'x.js'); assert.ok(rows[0].marks.at(-1)); assert.ok(!rows[0].marks[0])
})
test('a huge or nasty diff is read quickly', () => {
  const t = Date.now(), nasty = ['"'.repeat(599), '/*'.repeat(299), '`\\'.repeat(299), 'x'.repeat(5e5), '\u202e'.repeat(599)], n = 4000
  const f = parseDiff(`diff --git a/x b/x\n@@ -${n} +${n},${n} @@\n` + Array.from({ length: n }, (_, i) => '+' + nasty[i % 500 ? i % 3 : 3]).join('\n'))
  shade(f[0].hunks[0], 'x.js'); parts(nasty[4]); assert.ok(Date.now() - t < 3000, `${Date.now() - t} ms`)
  assert.equal(parseDiff('diff --git a/x b/x\n@@ -0,0 +1,30000 @@\n' + '+a\n'.repeat(30000)).cut, true)
})
