#!/usr/bin/env node
// node src/engine/cli.js --dir <checkout> --issue <file.md> [--driver claude] [--model m] [--effort e] [--usd 5] [--minutes 45] [--setup cmd] [--test cmd] [--repo owner/name] [--rules text]
// Prints the result as JSON. The issue file's first line is the title. Progress goes to stderr.
import { parseArgs } from 'node:util'
import { execFileSync } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { fix } from './index.js'

const s = { type: 'string' }
const { values: a } = parseArgs({ options: { dir: s, issue: s, driver: s, model: s, effort: s, usd: s, minutes: s, setup: s, test: s, repo: s, rules: s, number: s } })
if (!a.dir || !a.issue) { console.error('Usage: node src/engine/cli.js --dir <checkout> --issue <file.md> [--driver claude]'); process.exit(2) }
const dir = path.resolve(a.dir), [title, ...body] = fs.readFileSync(a.issue, 'utf8').split('\n')
const stop = new AbortController()
for (const sig of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.once(sig, () => stop.abort())
const set = o => Object.fromEntries(Object.entries(o).filter(([, v]) => v !== undefined))
const result = await fix({
  repo: a.repo || path.basename(dir), dir, base: execFileSync('git', ['-C', dir, 'rev-parse', 'HEAD'], { encoding: 'utf8' }).trim(),
  issue: { number: +(a.number || 1), title: title.replace(/^#+\s*/, ''), body: body.join('\n').trim(), comments: [] }, ...set({ rules: a.rules, setup: a.setup, test: a.test }),
}, { ...set({ driver: a.driver, model: a.model, effort: a.effort, maxUsd: a.usd && +a.usd, maxMinutes: a.minutes && +a.minutes }), signal: stop.signal, onStep: (step, text) => console.error(`${step}: ${text}`) })
console.log(JSON.stringify(result, null, 2))
process.exitCode = ['ready', 'part', 'done'].includes(result.outcome) ? 0 : 1
