// Carries many connections over one pair of pipes. During setup this runs in the box on `docker exec`'s stdin and stdout,
// and is the only way out: the box itself never has a network. box.js imports the same class for its end.
import net from 'node:net'
import { Duplex } from 'node:stream'

const OPEN = 0, DATA = 1, END = 2, ACK = 3, RESET = 4, WINDOW = 1 << 20

export class Mux {
  constructor(input, output, onStream) {
    Object.assign(this, { output, onStream, streams: new Map(), next: 1, rest: Buffer.alloc(0) })
    input.on('data', d => this.read(d))
    input.on('close', () => { for (const s of this.streams.values()) s.destroy() })
    input.on('error', () => {}); output.on('error', () => {})
  }
  send(id, type, body = Buffer.alloc(0)) {
    const head = Buffer.alloc(9)
    head.writeUInt32BE(id); head[4] = type; head.writeUInt32BE(body.length, 5)
    if (!this.output.destroyed) this.output.write(Buffer.concat([head, body]))
  }
  open() { const id = this.next++; this.send(id, OPEN); return this.stream(id) }
  stream(id) {
    let unacked = 0, wake = null, toAck = 0
    const s = new Duplex({
      allowHalfOpen: true,
      // One slow reader must not hold up the others, so each stream has its own window.
      write: (chunk, _, cb) => {
        for (let i = 0; i < chunk.length; i += 65536) this.send(id, DATA, chunk.subarray(i, i + 65536))
        unacked += chunk.length
        if (unacked > WINDOW) wake = cb; else cb()
      },
      read: () => { if (toAck) { const b = Buffer.alloc(4); b.writeUInt32BE(toAck); toAck = 0; this.send(id, ACK, b) } },
      final: cb => { this.send(id, END); cb() },
      destroy: (e, cb) => { if (this.streams.delete(id)) this.send(id, RESET); cb(e) },
    })
    s.on('error', () => {})
    s.got = (type, body) => {
      if (type === DATA) { toAck += body.length; s.push(Buffer.from(body)) }
      else if (type === END) s.push(null)
      else if (type === RESET) { this.streams.delete(id); s.destroy() }
      else if (type === ACK) { unacked -= body.readUInt32BE(0); if (wake && unacked <= WINDOW) { const w = wake; wake = null; w() } }
    }
    this.streams.set(id, s)
    return s
  }
  read(d) {
    this.rest = this.rest.length ? Buffer.concat([this.rest, d]) : d
    while (this.rest.length >= 9) {
      const id = this.rest.readUInt32BE(0), type = this.rest[4], len = this.rest.readUInt32BE(5)
      if (len > 1 << 20) return this.output.destroy()   // not our protocol
      if (this.rest.length < 9 + len) break
      const body = this.rest.subarray(9, 9 + len)
      this.rest = this.rest.subarray(9 + len)
      if (type === OPEN && this.onStream) this.onStream(this.stream(id))
      else this.streams.get(id)?.got(type, body)
    }
  }
}

if (process.argv[2] === 'listen') {
  const mux = new Mux(process.stdin, process.stdout)
  process.stdin.on('close', () => process.exit())
  net.createServer({ allowHalfOpen: true }, c => {
    const s = mux.open()
    c.on('error', () => s.destroy()); c.on('close', () => s.destroy()); s.on('close', () => c.destroy())
    c.pipe(s).pipe(c)
  }).listen(+process.argv[3], '127.0.0.1', () => process.stderr.write('ready\n'))
}
