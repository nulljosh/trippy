// What Claude Code starts as its only tool server. It only passes lines on: the tools live in the engine, behind this socket.
import net from 'node:net'
const s = net.connect(process.argv[2])
s.on('error', () => process.exit(1)).on('close', () => process.exit())
process.stdin.pipe(s).pipe(process.stdout)
