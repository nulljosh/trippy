# What a Python project needs, as JSON. Runs in a box of its own with no network, because reading an old setup.py means running it.
import configparser, glob, json, os, re, sys, tomllib

out = {"requires": [], "extras": {}, "groups": {}, "build": [], "python": None, "poetry_lock": [], "why": None}


def caret(v):
    """Poetry's ^1.2 and ~1.2 the way pip says them."""
    v = v.strip()
    if v in ("", "*"):
        return ""
    if v[0] in "^~" and not v.startswith("~="):
        n = [int(x) for x in re.findall(r"\d+", v)] or [0]
        if v[0] == "~":
            top = n[:1] + [n[1] + 1] if len(n) > 1 else [n[0] + 1]
        else:
            i = next((i for i, x in enumerate(n) if x), len(n) - 1)
            top = n[:i] + [n[i] + 1]
        return ">=%s,<%s" % (v[1:].strip(), ".".join(map(str, top)))
    return "==" + v if v[0].isdigit() else v


def poetry(deps):
    r = []
    for name, d in deps.items():
        if name == "python":
            continue
        for d in d if isinstance(d, list) else [d]:
            d = {"version": d} if isinstance(d, str) else d
            if d.get("optional") or d.get("path"):
                continue
            if d.get("git") or d.get("url"):
                r.append("%s @ %s" % (name, d.get("git") or d.get("url")))
                continue
            x = "[%s]" % ",".join(d["extras"]) if d.get("extras") else ""
            r.append(name + x + ",".join(caret(p) for p in d.get("version", "*").split(",")) + ("; " + d["markers"] if d.get("markers") else ""))
    return r


def groups(g, name, seen=()):
    r = []
    for d in g.get(name, []):
        if isinstance(d, str):
            r.append(d)
        elif d.get("include-group") and d["include-group"] not in seen:
            r += groups(g, d["include-group"], (*seen, name))
    return r


def lines(v):
    return [x.strip() for x in (v or "").splitlines() if x.strip()]


if os.path.exists("pyproject.toml"):
    t = tomllib.load(open("pyproject.toml", "rb"))
    p, po = t.get("project", {}), t.get("tool", {}).get("poetry", {})
    out["build"] = t.get("build-system", {}).get("requires", [])
    out["python"] = p.get("requires-python")
    out["requires"] = p.get("dependencies", []) + poetry(po.get("dependencies", {}))
    out["extras"] = p.get("optional-dependencies", {})
    g = t.get("dependency-groups", {})
    out["groups"] = {k: groups(g, k) for k in g}
    out["groups"].update({k: poetry(v.get("dependencies", {})) for k, v in po.get("group", {}).items()})
    if "dev-dependencies" in po:
        out["groups"]["dev"] = poetry(po["dev-dependencies"])
    for k, v in t.get("tool", {}).get("pdm", {}).get("dev-dependencies", {}).items():
        out["groups"].setdefault(k, v)
    for k, v in t.get("tool", {}).get("hatch", {}).get("envs", {}).items():
        out["groups"].setdefault(k, v.get("dependencies", []) + v.get("extra-dependencies", []))
    if isinstance(po.get("dependencies", {}).get("python"), str):
        out["python"] = caret(po["dependencies"]["python"])
if os.path.exists("poetry.lock"):
    try:
        seen = {}
        for p in tomllib.load(open("poetry.lock", "rb")).get("package", []):
            if not p.get("source"):
                seen.setdefault(p["name"], []).append(p["version"])
        out["poetry_lock"] = ["%s==%s" % (k, v[0]) for k, v in seen.items() if len(v) == 1]
    except Exception:
        pass
for f in ("setup.cfg", "tox.ini"):
    c = configparser.ConfigParser(interpolation=None, strict=False)
    try:
        c.read(f)
        out["requires"] += lines(c.get("options", "install_requires", fallback=""))
        out["python"] = out["python"] or c.get("options", "python_requires", fallback=None)
        if c.has_section("options.extras_require"):
            out["extras"].update({k: lines(v) for k, v in c.items("options.extras_require")})
        # "{" is tox's own variable, "py27: x" a condition: not worth guessing at.
        out["groups"].setdefault("tox", []).extend(x for x in lines(c.get("testenv", "deps", fallback="")) if "{" not in x and not re.match(r"[\w,-]+:", x))
    except Exception:
        pass
if os.path.exists("setup.py"):
    import setuptools, distutils.core

    def caught(**k):
        r = k.get("install_requires") or []
        out["requires"] += lines(r) if isinstance(r, str) else list(r)
        for e, v in (k.get("extras_require") or {}).items():
            out["extras"][e] = lines(v) if isinstance(v, str) else list(v)
        v = k.get("tests_require") or []
        out["groups"]["tests_require"] = lines(v) if isinstance(v, str) else list(v)
        v = k.get("setup_requires") or []
        out["build"] = list(out["build"]) + (lines(v) if isinstance(v, str) else list(v))
        out["python"] = out["python"] or k.get("python_requires")

    setuptools.setup = distutils.core.setup = caught
    sys.path.insert(0, os.getcwd())
    sys.argv = ["setup.py", "egg_info"]
    say = sys.stdout
    try:
        sys.stdout = sys.stderr
        exec(compile(open("setup.py").read(), "setup.py", "exec"), {"__file__": os.path.abspath("setup.py"), "__name__": "__main__"})
    except BaseException as e:
        out["why"] = "%s: %s" % (type(e).__name__, e)
    sys.stdout = say
print(json.dumps(out))
