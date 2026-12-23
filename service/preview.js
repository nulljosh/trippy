// node service/preview.js: the hosted front page as plain files under web/hosted/, for trippy.jaybulb.com/hosted/
// while sign-up is not open. Nothing there can sign in, take a card or call a server.
import { copyFileSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

const from = fileURLToPath(new URL('./web/', import.meta.url)), to = fileURLToPath(new URL('../web/hosted/', import.meta.url))
const ASK = 'mailto:info@jaybulb.com?subject=Trippy%20hosted'
mkdirSync(to, { recursive: true })
for (const f of ['tokens.css', 'base.css', 'fix.css', 'site.css', 'front.js', 'sample.js', 'dom.js', 'parts.js', 'words.js', 'diff.js', 'icon.svg', 'favicon.svg', 'apple-touch-icon.png'])
  copyFileSync(from + f, to + f)

let page = readFileSync(from + 'index.html', 'utf8')
const swap = (find, put) => {
  if (!find.test(page)) throw new Error(`the front page no longer has ${find}: update service/preview.js`)
  page = page.replace(find, put)
}
swap(/(href|src)="\/(?=[\w-]+\.(css|js|svg|png)")/g, '$1="')
swap(/<title>.*<\/title>/, '<title>Trippy, hosted. Coming soon.</title>')
swap(/(<meta name="description" content="[^"]*)"/, '$1 Opening soon."')
swap(/<a class="brand" href="\/">/, '<a class="brand" href="./">')
swap(/<nav aria-label="Main">.*?<\/nav>/, '<nav aria-label="Main"><a href="/">Mac app</a></nav>')
swap(/<a class="btn go big" href="\/auth\/github">Connect GitHub<\/a>/, `<a class="btn go big" href="${ASK}">Ask for early access</a>\n    <p class="terms">Not open yet. The Mac app is free and works today.</p>`)
swap(/\s*<section class="wrap score-link"[\s\S]*?<\/section>/, '')
swap(/<a href="https:\/\/trippy\.jaybulb\.com">Trippy for Mac<\/a>/, '<a href="/">Trippy for Mac</a>')
swap(/<nav aria-label="Footer">.*?<\/nav>/, `<nav aria-label="Footer"><a href="/privacy">Privacy</a><a href="https://github.com/nulljosh/trippy">Source</a><a href="${ASK}">Ask a question</a></nav>`)
writeFileSync(to + 'index.html', page)
console.log('web/hosted written')
