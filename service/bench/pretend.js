// Engines that need no model, to test the measurement itself: one does nothing, one hands in the maintainers' change, one also breaks something.
import fs from 'node:fs'
import path from 'node:path'
import { git, heldDir, splitDiff, isTest } from './lib.js'

const CODE = /\.(py|pyi|js|mjs|cjs|ts|tsx|go)$/

export const pretend = (kind, t) => async task => {
  const diffNow = async () => {
    await git(task.dir, ['add', '-A', '-f'])
    return (await git(task.dir, ['diff', '--cached', '--binary', task.base])).out
  }
  let diff = ''
  if (kind !== 'nothing') {
    const real = path.join(heldDir(t), 'fix.diff')
    await git(task.dir, ['apply', '--whitespace=nowarn', real])
    if (kind === 'break') {
      const file = splitDiff(fs.readFileSync(real, 'utf8')).flatMap(p => p.files).find(f => CODE.test(f) && !isTest(f) && fs.existsSync(path.join(task.dir, f)))
      if (!file) throw new Error('nothing to break')
      fs.appendFileSync(path.join(task.dir, file), '\n)]} this does not parse {[(\n')
    } else if (kind !== 'real') throw new Error(`no pretend engine called ${kind}`)
    diff = await diffNow()
  }
  return {
    outcome: diff ? 'ready' : 'stuck', summary: `pretend: ${kind}`, why: diff ? '' : 'did nothing', files: splitDiff(diff).flatMap(p => p.files), diff,
    tests: null, review: { verdict: diff ? 'merge' : 'hold', why: '' }, cost: { usd: 0.01, calls: [] }, seconds: 1
  }
}
