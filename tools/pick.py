"""Pick the files a small model needs for one issue: pick.py <issue.md> [characters]. Run inside the checkout.
Rare words count more than common ones, and the list stops before it would fill the model's window.
With MODEL set, that Ollama model names the likely files first, from the file list."""
import json, math, os, re, subprocess, sys, urllib.request

text = open(sys.argv[1], errors="ignore").read()
room = int(sys.argv[2]) if len(sys.argv) > 2 else 36000
skip = {"needs", "should", "would", "there", "their", "which", "about", "from", "under", "with", "that", "this", "like", "more", "roadmap", "ingested", "note", "have", "what", "when"}
names = set(re.findall(r"[\w./-]+\.(?:js|mjs|ts|tsx|jsx|py|go|rs|swift|kt|java|rb|json|toml|ya?ml|sh|css|html|md|plist)\b", text))
words = {w.lower() for w in re.findall(r"[A-Za-z][A-Za-z0-9]{3,}", text)} - skip
files = [f for f in subprocess.run(["git", "ls-files"], capture_output=True, text=True).stdout.split("\n")
         if re.search(r"\.(js|mjs|ts|tsx|jsx|py|go|rs|swift|kt|java|rb|css|html|yml|plist|md)$", f)
         and not re.search(r"(^|/)(node_modules|vendor|dist|build|\.github|\.claude)/|\.min\.|(^|/)(roadmap|CHANGELOG)\.md$", f)]
src = {}
for f in files:
    try:
        t = open(f, errors="ignore").read()
    except OSError:
        continue
    if len(t) <= room:
        src[f] = t
seen = {w: sum(w in t.lower() for t in src.values()) for w in words}
def score(f):
    low, path = src[f].lower(), f.lower()
    s = sum(math.log(len(src) / seen[w] + 1) * (1 + 2 * (w in path)) for w in words if seen[w] and (w in low or w in path))
    return s + 20 * any(f.endswith(n.lstrip("./")) for n in names)
def ask(ranked):
    """The model's own guess. Any failure just leaves the keyword order."""
    if not os.environ.get("MODEL"):
        return []
    q = (f"An issue in a code project:\n\n{text[:3000]}\n\nIts files:\n" + "\n".join(ranked[:350]) +
         "\n\nWhich of these files would have to change? Answer with up to 5 paths from the list, most likely first, one per line, nothing else.")
    body = json.dumps({"model": os.environ["MODEL"], "stream": False, "options": {"num_ctx": 16384, "temperature": 0}, "messages": [{"role": "user", "content": q}]}).encode()
    base = os.environ.get("OLLAMA_API_BASE", "http://127.0.0.1:11434")
    try:
        with urllib.request.urlopen(urllib.request.Request(base + "/api/chat", body, {"Content-Type": "application/json"}), timeout=1200) as r:
            said = json.load(r)["message"]["content"]
    except Exception as e:
        print("no answer:", e, file=sys.stderr); return []
    print("she picked:", said.replace("\n", " "), file=sys.stderr)
    return [f for l in said.split("\n") if (f := re.sub(r"^[\s\d.*`-]+|[`\s]+$", "", l)) in src][:5]


ranked = sorted(src, key=score, reverse=True)
mine = ask(ranked)
left = room
for f in mine + [f for f in ranked[:12 if not mine else 3] if f not in mine]:
    if (f in mine or score(f) > 0) and len(src[f]) <= left:
        left -= len(src[f]); print(f)
