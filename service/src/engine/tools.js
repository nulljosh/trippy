// The tools the model gets, the same for both drivers. All of them act inside the box.
import { refuse } from './guard.js'
import { trim } from './project.js'

const str = description => ({ type: 'string', description }), int = description => ({ type: 'integer', description }), yes = description => ({ type: 'boolean', description })
const tool = (name, description, properties, required) => ({ name, description, input_schema: { type: 'object', properties, required, additionalProperties: false } })

export const READ = [
  tool('read', 'Read a text file with line numbers. Up to 400 lines at a time.', { path: str('Path from the project root'), from: int('First line, from 1'), lines: int('How many lines') }, ['path']),
  tool('search', 'Search file contents with a regular expression (ripgrep). Gives path:line:text.', { pattern: str('Regular expression'), path: str('Only in this file or folder'), glob: str('Only files like this, such as *.ts'), context: int('Lines around each hit'), names: yes('Only file names'), literal: yes('Take the pattern as plain text') }, ['pattern']),
  tool('list', 'List the project\'s files. Big folders are folded into counts.', { path: str('Folder'), glob: str('Only files like this, such as **/*.py') }, []),
]
export const WRITE = [
  ...READ,
  tool('edit', 'Replace exact text in a file. "old" must be in the file exactly once, spaces included, unless "all" is set.', { path: str('Path from the project root'), old: str('Text to replace, without line numbers'), new: str('Text to put there'), all: yes('Replace every occurrence') }, ['path', 'old', 'new']),
  tool('write', 'Make a new file, or replace a whole one. For a change to an existing file use edit.', { path: str('Path from the project root'), content: str('The whole file') }, ['path', 'content']),
  tool('run', 'Run a shell command (bash) in the project root. No network. Long output is cut in the middle and kept in a file you can read or search.', { command: str('The command'), seconds: int('Time limit, 120 unless you say otherwise, at most 600') }, ['command']),
]

/** Checks what the model sent against the schema. Nothing else does: streamed tool input arrives unchecked. */
export function invalid(def, input) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) return 'The input is not an object.'
  const s = def.input_schema
  for (const k of s.required) if (input[k] === undefined) return `"${k}" is missing.`
  for (const [k, v] of Object.entries(input)) {
    const t = s.properties[k]?.type
    if (!t) return `There is no "${k}" here. Use ${Object.keys(s.properties).join(', ')}.`
    if (t === 'integer' ? !Number.isInteger(v) : typeof v !== t) return `"${k}" must be ${t === 'integer' ? 'a whole number' : `a ${t}`}.`
  }
  return null
}

const words = { read: i => `Read ${i.path}`, search: i => `Searched for ${i.pattern}`, list: i => `Listed ${i.path || 'the files'}`, edit: i => `Edited ${i.path}`, write: i => `Wrote ${i.path}`, run: i => `Ran ${i.command}` }

/** Gives a function that carries out one tool call: (name, input) => { ok, out }. */
export function hands(box, defs, onText = () => {}) {
  return async (name, input) => {
    const def = defs.find(d => d.name === name)
    if (!def) return { ok: false, out: `There is no tool called ${name}.` }
    const bad = invalid(def, input)
    if (bad) return { ok: false, out: bad }
    onText(words[name](input).split('\n')[0].slice(0, 160))
    if (name === 'edit' || name === 'write') { const no = refuse([input.path.replace(/^\/work\/repo\//, '').replace(/^\.\//, '')]); if (no) return { ok: false, out: `${no} Leave it alone.` } }
    if (name !== 'run') return box.tool(name, input)
    const r = await box.run(input.command, { seconds: Math.min(600, Math.max(1, input.seconds || 120)) }), text = trim(r.out)
    const head = r.late ? `Stopped after ${Math.round(r.seconds)} s (the time limit).` : `Exit ${r.code}, ${r.seconds.toFixed(1)} s.`
    return { ok: true, out: `${head}${text.length < r.out.trimEnd().length ? ` All of it is in ${r.file}.` : ''}\n${text}`.trimEnd() }
  }
}
