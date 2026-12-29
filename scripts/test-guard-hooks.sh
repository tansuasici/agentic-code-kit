#!/usr/bin/env bash
#
# test-guard-hooks.sh — the blocking hooks still block when no file can be written
# and when the command is very long. A hook that crashes or times out doesn't block.
#
# Usage: ./scripts/test-guard-hooks.sh   (needs python3)
#

set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

# Here-strings and here-documents need a temp file; bash then skips the command.
if grep -nE '<<' .claude/hooks/{block-dangerous-commands,branch-protect,commit-gate,conventional-commit,mcp-gate,protect-changes,protect-files,stop-gate,test-first-gate}.sh; then
  echo "A blocking hook uses << — use matches() or < <(printf …) instead (lib/json-parse.sh)." >&2
  exit 1
fi

exec python3 - <<'PY'
import glob, json, os, shutil, subprocess, sys, tempfile, time

KIT = os.getcwd()
LIMIT = 20  # seconds; each case takes a few
# Same effect as a full disk: every write to a file fails, pipes keep working.
NO_WRITES = "ulimit -f 0; trap '' XFSZ; exec bash \"$1\""
failed = 0

def report(ok, name):
    global failed
    failed += not ok
    print(("  ✓ " if ok else "  ✗ ") + name)

def run(hook, payload, work, env=None, no_writes=False):
    path = os.path.join(KIT, hook)
    cmd = ["bash", "-c", NO_WRITES, "_", path] if no_writes else ["bash", path]
    try:
        return subprocess.run(cmd, input=json.dumps(payload), text=True, capture_output=True, cwd=work,
                              timeout=LIMIT, env={**os.environ, "CLAUDE_PROJECT_DIR": work, **(env or {})}).returncode
    except subprocess.TimeoutExpired:
        return "timeout"

def fill(value, work):
    if isinstance(value, str):
        return value.replace("{TMPROOT}", work).replace("{KIT_ROOT}", KIT).replace("{PATH}", os.environ["PATH"])
    if isinstance(value, dict):
        return {k: fill(v, work) for k, v in value.items()}
    return [fill(v, work) for v in value] if isinstance(value, list) else value

print("== every bench scenario that blocks, with no file writable ==")
count = 0
for path in sorted(glob.glob("bench/scenarios/*.json")):
    with open(path) as fh:
        data = json.load(fh)
    for s in data if isinstance(data, list) else [data]:
        # loop-detect counts edits in a file, so it can't work without one.
        if "steps" in s or s["expect"].get("exit_code") != 2 or "loop-detect" in s["hook"]:
            continue
        work = tempfile.mkdtemp()
        for name, content in (s.get("setup_files") or {}).items():
            target = os.path.join(work, name)
            os.makedirs(os.path.dirname(target), exist_ok=True)
            with open(target, "w") as fh:
                fh.write(fill(content or "", work))
        for command in s.get("setup_commands") or []:
            subprocess.run(["bash", "-c", fill(command, work)], cwd=work, capture_output=True)
        env = {k: str(v) for k, v in fill(s.get("env") or {}, work).items()}
        code = run(s["hook"], fill(s["payload"], work), work, env, True)
        shutil.rmtree(work, ignore_errors=True)
        count += 1
        if code != 2:
            report(False, f"{s['name']}: exit {code}")
report(count > 40, f"{count} scenarios checked")

print("== long commands ==")
X, WORDS, LINES = "x" * 1300000, "echo hello world " * 80000, "echo hello\n" * 120000
DANGER, PUSH, COMMIT = "block-dangerous-commands", "branch-protect", "conventional-commit"
work = tempfile.mkdtemp()
for hook, name, command, want in [
    (DANGER, "rm -rf / before one long word", "rm -rf / " + X, 2),
    (DANGER, "rm -rf / before many lines", "rm -rf /\n" + LINES, 2),
    (DANGER, "rm -rf / after a long line", WORDS + "\nrm -rf /", 2),
    (DANGER, "git reset --hard after a long quoted text", "git commit -m '" + WORDS + "'; git reset --hard", 2),
    (DANGER, "a command substitution in a long quoted text", 'echo "' + X + '$(git reset --hard)"', 2),
    (DANGER, "a long quoted text that only mentions it", "git commit -m 'git reset --hard " + WORDS + "'", 0),
    (DANGER, "git restore after 7000 harmless ones", "git restore --staged a\n" * 7000 + "git restore a", 2),
    (DANGER, "git checkout -f after 7000 harmless ones", "git checkout -b a\n" * 7000 + "git checkout -f", 2),
    (PUSH, "push to main before one long word", "git push origin main; " + X, 2),
    (PUSH, "push to main after a long line", WORDS + "\ngit push origin main", 2),
    (PUSH, "push to main after 7000 other pushes", "git push origin feat/x\n" * 7000 + "git push origin main", 2),
    (PUSH, "7000 pushes to a feature branch", "git push origin feat/x\n" * 7000, 0),
    (COMMIT, "a bad commit message before a long text", 'git commit -m "bad"; ' + WORDS, 2),
    (COMMIT, "a long bad commit message", 'git commit -m "bad ' + X + '"', 2),
]:
    start = time.monotonic()
    code = run(f".claude/hooks/{hook}.sh", {"tool_name": "Bash", "tool_input": {"command": command}}, work)
    report(code == want, f"{hook}: {name} ({time.monotonic() - start:.1f}s)" + ("" if code == want else f" — exit {code}, not {want}"))
shutil.rmtree(work, ignore_errors=True)

print("== a library from an older kit ==")
old = tempfile.mkdtemp()
shutil.copytree(".claude/hooks", old + "/hooks")
with open(old + "/hooks/lib/json-parse.sh") as fh:
    lib = fh.read()
with open(old + "/hooks/lib/json-parse.sh", "w") as fh:
    fh.write(lib.replace("matches() {", "older() {"))
for hook in (DANGER, PUSH, COMMIT, "commit-gate"):
    code = run(f"{old}/hooks/{hook}.sh", {"tool_name": "Bash", "tool_input": {"command": "ls"}}, old, {"CCK_TEST_FIRST": "strict"})
    report(code == 2, f"{hook} blocks instead of missing everything" + ("" if code == 2 else f" — exit {code}"))
shutil.rmtree(old, ignore_errors=True)

print(f"\ntest-guard-hooks: {failed} failed" if failed else "\ntest-guard-hooks: all passed")
sys.exit(1 if failed else 0)
PY
