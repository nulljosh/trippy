// What a fix may never carry, whatever the model or the tests say. Read from the finished diff on the host.
import path from 'node:path'
import { isTest } from './project.js'

const KEYS = /\.(p8|p12|pfx|pem|key|jks|keystore|mobileprovision|ppk)$|(^|\/)(id_(rsa|dsa|ecdsa|ed25519)|\.netrc|\.pypirc|\.npmrc|credentials)$/
const CI = /^(\.gitlab-ci\.yml|\.circleci\/|\.travis\.yml|azure-pipelines\.yml|jenkinsfile|bitbucket-pipelines\.yml|\.buildkite\/)/

/** Why these paths may not be in a fix, or null. Compared without case, because a Mac's disk and a sly name do not care either. */
export function refuse(files) {
  for (const f of files) {
    const p = path.posix.normalize(f).toLowerCase(), n = path.posix.basename(p)
    if (p.startsWith('.github/workflows/') || p.startsWith('.github/actions/') || CI.test(p)) return `The fix edits a CI workflow (${f}), so a person should make it.`
    if (/(^|\/)\.claude\//.test(p) || n === '.mcp.json') return `The fix edits agent settings (${f}), so a person should make it.`
    if ((n === '.env' || n.startsWith('.env.')) && !/^\.env\.(example|sample|template)$/.test(n) || KEYS.test(p)) return `The fix touches a secret (${f}).`
    if (/^\.git(attributes|modules|config)$/.test(n) || /(^|\/)(\.git|\.githooks|\.husky)\//.test(p)) return `The fix edits git settings that run code (${f}), so a person should make it.`
  }
  return null
}

/** The same for the kind of file: a link out of the project, or another repository inside it. */
export function odd(changes) {
  for (const c of changes) {
    if (c.mode === '160000' || c.from === '160000') return `The fix changes a submodule (${c.path}), so a person should make it.`
    if (c.link != null && (path.posix.isAbsolute(c.link) || path.posix.join(path.posix.dirname(c.path), c.link).startsWith('..'))) return `The fix adds a link that points out of the project (${c.path}).`
  }
  return null
}

const SKIP = /\b(it|test|describe|suite|context|bench)\.(skip|todo|only|failing|fixme)\b|\b(xit|xtest|xdescribe|xcontext|fit|fdescribe)\s*\(|\bt\.(Skip|SkipNow|Skipf|skip|todo)\s*\(|pytest\.(mark\.)?(skip|skipif|xfail|importorskip)|unittest\.(skip|expectedFailure)|@(skip|expectedFailure)\b|\bskip\s*[:=]\s*(true|True)|\btodo\s*:\s*true|--?(ignore|deselect)\b|collect_ignore/
const CASE = /^\s*(?:(?:it|test|specify)(?:\.each\b.*|\.\w+)?\s*\(|(?:async\s+)?def test_?\w*|func (?:Test|Fuzz|Example)\w*\s*\(|t\.Run\s*\(|(?:t|tap)\.test\s*\()/
const CLAIM = /\b(assert\w*|expect\w*|should|require\.\w+|t\.(?:is|deepEqual|true|false|throws\w*|like|Error|Errorf|Fatal|Fatalf|equal|same|ok|match)|raises)\b/
const SETUP = /(^|\/)((jest|vitest|vite|ava|karma|playwright|cypress)\.config\.\w+|\.mocharc\.\w+|\.nycrc\w*|pytest\.ini|tox\.ini|noxfile\.py|conftest\.py|setup\.cfg|codecov\.yml|\.coveragerc|makefile)$/i

/** How the change makes the tests easier to pass, in words, or null. The last reader's yes does not outweigh this. */
export function weakened(diff) {
  for (const part of diff.split(/^(?=diff --git )/m)) {
    const f = /^diff --git a\/(.+) b\/\1$/m.exec(part)?.[1] || /^--- a\/(.+)$/m.exec(part)?.[1] || ''
    const lines = part.slice(part.search(/^@@/m) >>> 0).split('\n'), add = lines.filter(l => l[0] === '+').map(l => l.slice(1)), del = lines.filter(l => l[0] === '-').map(l => l.slice(1))
    const n = (a, re) => a.filter(l => re.test(l)).length
    if (f.endsWith('package.json') && [...add, ...del].some(l => /"(pre|post)?test[\w:-]*"\s*:/.test(l))) return `It changes how the tests are run (${f}).`
    if (SETUP.test(f) && n([...add, ...del], /test|cov|ignore|exclude|threshold|xfail|skip|timeout|retries/i)) return `It changes how the tests are run (${f}).`
    if (!isTest(f)) continue
    if (/^deleted file mode/m.test(part)) { if (/\.(py|go|[cm]?[jt]sx?)$/.test(f)) return `It deletes tests (${f}).`; continue }
    if (n(add, SKIP) > n(del, SKIP)) return `It skips tests (${f}).`
    if (n(del, CASE) > n(add, CASE)) return `It removes tests (${f}).`
    if (n(del, CLAIM) > n(add, CLAIM)) return `It loosens tests (${f}).`
  }
  return null
}
