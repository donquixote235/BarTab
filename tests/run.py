"""BarTab tests: loads the addon with stand-ins for the game and runs each
tests/t_*.lua, comparing what it prints with tests/expected/<name>.txt.

    python3 tests/run.py            run every test
    python3 tests/run.py t_quest    run the tests whose names contain t_quest
    python3 tests/run.py --update   save the current output as expected

Needs Python 3 and lupa (pip install lupa). Not part of the addon.
"""
import os, re, sys
from lupa import lua51

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)


def addon_files():
    files = []
    with open(os.path.join(ROOT, "BarTab.toc"), encoding="utf-8") as toc:
        for line in toc:
            line = line.strip()
            if line.endswith(".lua") and not line.startswith("#"):
                files.append(line)
    return files


def lua_str(path):
    return '"' + path.replace("\\", "/") + '"'


def run(test_path):
    rt = lua51.LuaRuntime()
    out = []
    rt.globals().print = lambda *a: out.append("\t".join(str(x) for x in a))
    with open(os.path.join(HERE, "wow_stub.lua"), encoding="utf-8") as f:
        rt.execute(f.read())
    loader = "NS = {}\n"
    for name in addon_files():
        loader += 'do local f, e = loadfile(%s) if not f then print("LOAD ERROR " .. e) else ' \
                  'local ok, err = pcall(f, "BarTab", NS) if not ok then print("RUN ERROR %s: " .. tostring(err)) end end end\n' \
                  % (lua_str(os.path.join(ROOT, name)), name)
    # A login, as the game would: saved data, then the login itself.
    # (The first-run question is answered already, except in its own test.)
    loader += 'FireEvent("ADDON_LOADED", "BarTab")\nif NS.settings then NS.settings.firstRunAsked = true end\nFireEvent("PLAYER_LOGIN")\nRunTimers(20)\n'
    try:
        rt.execute(loader)
        with open(test_path, encoding="utf-8") as f:
            rt.execute(f.read())
    except Exception as e:  # a Lua error in the test itself
        out.append("ERROR: " + str(e).split("\n")[0])
    # Table addresses differ every run.
    return [re.sub(r"0x[0-9a-f]+", "0x", line) for line in out]


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    update = "--update" in sys.argv
    tests = sorted(n for n in os.listdir(HERE) if n.startswith("t_") and n.endswith(".lua"))
    if args:
        tests = [t for t in tests if any(a in t for a in args)]
    failed = 0
    for name in tests:
        out = run(os.path.join(HERE, name))
        text = "\n".join(out) + "\n"
        expected_path = os.path.join(HERE, "expected", name[:-4] + ".txt")
        if update or not os.path.exists(expected_path):
            with open(expected_path, "w", encoding="utf-8") as f:
                f.write(text)
            print("saved    " + name)
            continue
        with open(expected_path, encoding="utf-8") as f:
            expected = f.read()
        if expected == text:
            print("ok       " + name)
        else:
            failed += 1
            print("CHANGED  " + name)
            import difflib
            for line in difflib.unified_diff(expected.splitlines(), out, "expected", "now", lineterm="", n=1):
                print("    " + line)
    if failed:
        print("%d of %d changed" % (failed, len(tests)))
        sys.exit(1)


if __name__ == "__main__":
    main()
