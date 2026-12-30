#!/usr/bin/env bash
#
# test-guard-hooks.sh — the blocking hooks still block when no file can be written
# and when the command is very long. A hook that crashes or times out doesn't block.
# Also: stop-gate lets a session with nothing to verify end in that state, and the
# secret and Unicode scans work without file(1), and the cached python3 answer never
# writes through a link.
#
# Usage: ./scripts/test-guard-hooks.sh   (needs python3)
#

set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

# Here-strings and here-documents need a temp file; bash then skips the command.
if grep -nE '<<' .claude/hooks/{block-dangerous-commands,branch-protect,commit-gate,conventional-commit,mcp-gate,protect-changes,protect-files,secret-scan,stop-gate,test-first-gate,unicode-scan}.sh \
  .claude/hooks/lib/{gate-state,project-commands,python3,state-counter,stop-retry}.sh; then
  echo "One of these hooks uses << — use matches() or < <(printf …) instead (lib/json-parse.sh)." >&2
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

print("== stop-gate when no file can be written ==")
def stop_case(name, want, source=None, state_dir=True, read_only=False):
    work = os.path.realpath(tempfile.mkdtemp())
    env = {"TMPDIR": work + "/tmp"}
    os.mkdir(work + "/tmp")
    subprocess.run(["git", "init", "-q", work], check=True)
    if state_dir:
        os.mkdir(work + "/.hook-state")
    if source is not None:
        target = work + "/a.sh"
        with open(target, "w") as fh:
            fh.write(source)
        run(".claude/hooks/quality-gate.sh",
            {"tool_name": "Edit", "session_id": "s", "tool_input": {"file_path": target}}, work, env)
    if read_only:
        os.chmod(work + "/.hook-state", 0o555)
    code = run(".claude/hooks/stop-gate.sh", {"session_id": "s", "cwd": work}, work, env, not read_only)
    if read_only:
        os.chmod(work + "/.hook-state", 0o755)
    shutil.rmtree(work, ignore_errors=True)
    report(code == want, name + ("" if code == want else f" — exit {code}, want {want}"))

stop_case("a failed edit blocks", 2, "if\n")
stop_case("a passed edit doesn't", 0, "echo hi\n")
stop_case("no edit doesn't", 0)
stop_case("no .hook-state doesn't", 0, state_dir=False)
stop_case("read-only .hook-state: a failed edit blocks", 2, "if\n", read_only=True)
stop_case("read-only .hook-state: a passed edit doesn't", 0, "echo hi\n", read_only=True)
stop_case("read-only .hook-state: no edit doesn't", 0, read_only=True)

work = os.path.realpath(tempfile.mkdtemp())
subprocess.run(["git", "init", "-q", work], check=True)
with open(work + "/a.sh", "w") as fh:
    fh.write("if\n")
edit = {"tool_name": "Edit", "session_id": "s", "tool_input": {"file_path": work + "/a.sh"}}
report(run(".claude/hooks/quality-gate.sh", edit, work, None, True) == 2, "an edit made meanwhile is reported to Claude")
report(run(".claude/hooks/stop-gate.sh", {"session_id": "s", "cwd": work}, work, None, True) == 2, "and blocks")
shutil.rmtree(work, ignore_errors=True)

print("== the scans, with and without file(1) ==")
def path_without(*names):
    bin_dir = tempfile.mkdtemp()
    for d in reversed(os.environ["PATH"].split(os.pathsep)):
        for name in os.listdir(d) if os.path.isdir(d) else []:
            link = os.path.join(bin_dir, name)
            if name not in names:
                if os.path.lexists(link):
                    os.unlink(link)
                os.symlink(os.path.join(d, name), link)
    return bin_dir

def scan_case(name, hook, file_name, content, warns, path=None, no_writes=False):
    work = tempfile.mkdtemp()
    target = os.path.join(work, file_name)
    with open(target, "wb") as fh:
        fh.write(content)
    hook = os.path.join(KIT, ".claude/hooks", hook + ".sh")
    cmd = ["bash", "-c", NO_WRITES, "_", hook] if no_writes else ["bash", hook]
    out = subprocess.run(cmd, cwd=work, capture_output=True, text=True, timeout=LIMIT,
                         input=json.dumps({"tool_name": "Write", "tool_input": {"file_path": target}}),
                         env={**os.environ, "CLAUDE_PROJECT_DIR": work, "PATH": path or os.environ["PATH"]}).stdout
    shutil.rmtree(work, ignore_errors=True)
    report(("additionalContext" in out) == warns, name)

SECRET = b"postgres://app:example-pass@db.example.com/app"
HIDDEN = "a = 1 # \u200b\n".encode()
no_file, no_perl = path_without("file"), path_without("file", "perl")
for label, path in (("with file(1)", None), ("without file(1)", no_file)):
    scan_case(f"secret-scan: source file, {label}", "secret-scan", "a.py", b"DB = '" + SECRET + b"'\n", True, path)
    scan_case(f"secret-scan: JSON, {label}", "secret-scan", "a.json", b'{"db": "' + SECRET + b'"}\n', True, path)
    scan_case(f"secret-scan: binary skipped, {label}", "secret-scan", "a.bin", b"\0\1" + SECRET, False, path)
    scan_case(f"unicode-scan: hidden character, {label}", "unicode-scan", "a.py", HIDDEN, True, path)
scan_case("unicode-scan: without perl", "unicode-scan", "a.py", HIDDEN, True, no_perl)
scan_case("unicode-scan: without perl, no file writable", "unicode-scan", "a.py", HIDDEN, True, no_perl, True)
scan_case("unicode-scan: kit-allow-unicode", "unicode-scan", "a.py", b"# kit-allow-unicode\n" + HIDDEN, False)
scan_case("secret-scan: no file writable", "secret-scan", "a.json", SECRET, True, None, True)
for d in (no_file, no_perl):
    shutil.rmtree(d, ignore_errors=True)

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

print("== the cached python3 answer ==")
def cache_case(name, prepare, check):
    work = tempfile.mkdtemp()
    cache = os.path.join(work, "cck-python3-usable")
    prepare(work, cache)
    subprocess.run(["bash", "-c", 'source "$1"; python3_usable', "_", ".claude/hooks/lib/python3.sh"],
                   env={**os.environ, "TMPDIR": work}, capture_output=True, timeout=LIMIT)
    report(check(work, cache), name)
    shutil.rmtree(work, ignore_errors=True)
def write(path, text):
    with open(path, "w") as fh:
        fh.write(text)
def read(path):
    with open(path) as fh:
        return fh.read().strip()
PY3 = shutil.which("python3")
def linked(work, cache):
    write(work + "/mine", "my file")
    os.symlink(work + "/mine", cache)
def outdated(work, cache):
    write(cache, "/old/python3")
cache_case("it is written, with no temporary file left", lambda w, c: None, lambda w, c: read(c) == PY3 and len(os.listdir(w)) == 1)
cache_case("a link there is replaced, the file behind it is not touched", linked, lambda w, c: read(w + "/mine") == "my file" and not os.path.islink(c) and read(c) == PY3)
cache_case("an outdated answer is replaced", outdated, lambda w, c: read(c) == PY3)
cache_case("a folder there is left alone", lambda w, c: os.mkdir(c), lambda w, c: os.listdir(c) == [] and len(os.listdir(w)) == 1)

print("== git behind global options ==")
OPTIONS = ["", "-c user.name=x ", '-c user.name="A B" -c user.email=a@b.c ', "-c user.name='A B' ", '-c "user.name=A B" ',
           "-c user.name=A\\ B ", '-c user.name="A \\"B\\" C" ', "-C /tmp/x ", '-C "/tmp/a b" ', "--no-pager ", "-P ",
           "--git-dir=/tmp/x ", '--git-dir="/tmp/a b" ', "--git-dir /tmp/x --work-tree /tmp/x ", "-c a=b --no-pager -C /tmp "]
def git_case(hook, command, want, work, env=None, note=""):
    payload = {"tool_name": "Bash", "session_id": "s", "cwd": work, "tool_input": {"command": command}}
    code = run(f".claude/hooks/{hook}.sh", payload, work, env)
    report(code == want, f"{hook}: {command.replace(work, 'DIR')}{note}" + ("" if code == want else f" — exit {code}, not {want}"))
work = tempfile.mkdtemp()
for o in OPTIONS:
    git_case(COMMIT, f'git {o}commit -m "update stuff"', 2, work)
    git_case(COMMIT, f'git {o}commit -m "feat: add stuff"', 0, work)
    git_case(PUSH, f"git {o}push origin main", 2, work)
    git_case(PUSH, f"git {o}push origin feat/x", 0, work)
    git_case(DANGER, f"git {o}reset --hard", 2, work)
for command, want in [
    ('git commit --message="update stuff"', 2),
    ("git commit --message='update stuff'", 2),
    ('git commit --message="feat: add stuff"', 0),
    ("git commit -m update", 2),
    ("git commit -am update && ls", 2),
    ("(cd x && git commit -m update)", 2),
    ("git commit --message=update", 2),
    ("git commit --message update", 2),
    ("git commit -m feat:\\ add\\ stuff", 0),
    ('git commit -m feat:" add stuff"', 0),
    ("git commit -m $MESSAGE", 0),
    ("git commit --amend --no-edit", 0),
    ("git commit -F message.txt && python3 -m pytest", 0),
    ("python3 -m pytest && git commit -F message.txt", 0),
    ("git commit -F - <<'EOF'\nfeat: add stuff\n\nrun python3 -m pytest\nEOF", 0),
    ("git commit -m \"$(cat <<'EOF'\nfeat: add stuff\n\nrun python3 -m pytest\nEOF\n)\"", 0),
    ('git commit-tree -m "update stuff" HEAD', 0),
    ('git commit-graph write && gh release create -n "x" -m "update stuff"', 0),
    ('git -c a=b log --grep "commit" -m "x"', 0),
]:
    git_case(COMMIT, command, want, work)
shutil.rmtree(work, ignore_errors=True)

base = os.path.realpath(tempfile.mkdtemp())
work, other = base + "/a project", base + "/other repo"
for d in (work, other):
    os.makedirs(d + "/src")
    subprocess.run(["git", "init", "-q", d], check=True)
write(work + "/src/a.test.ts", "")
os.mkdir(work + "/.hook-state")
write(work + "/.hook-state/test-run-log.tsv", "s\tsrc/a.test.ts\tsrc/a.ts\tfailed\t1\tx\n")
RED_TEST = " (red test here)"
for command, want in [
    ("git commit -m x", 2),
    ("git -c user.name='A B' commit -m x", 2),
    ("git --no-pager commit -m x", 2),
    (f'git -C "{work}" commit -m x', 2),
    ("git -C src commit -m x", 2),
    ("git -C . commit -m x", 2),
    (f'git -C "{other}" commit -m x', 0),
    ('git -C "../other repo" commit -m x', 0),
    ("git -C ../other\\ repo commit -m x", 0),
    ("git -C .. -C 'other repo' commit -m x", 0),
    (f'git -C "{other}" commit -m x && git commit -m x', 2),
    ('git -C "$REPO" commit -m x', 2),
    ("git -C /no/such/directory commit -m x", 2),
    ("git commit -C HEAD", 2),
    ("git commit-tree -m x HEAD", 0),
]:
    git_case("commit-gate", command, want, work, {"CCK_TEST_FIRST": "strict"}, RED_TEST)
shutil.rmtree(base, ignore_errors=True)

print("== a library from an older kit ==")
old = tempfile.mkdtemp()
shutil.copytree(".claude/hooks", old + "/hooks")
with open(old + "/hooks/lib/json-parse.sh") as fh:
    lib = fh.read()
for missing, text in (("matcher", lib.replace("matches() {", "older() {")),
                      ("git pattern", lib.replace("\nGIT_CMD=", "\nOLD_CMD=").replace("\nGIT_COMMIT=", "\nOLD_COMMIT=").replace("${GIT_CMD}", ""))):
    write(old + "/hooks/lib/json-parse.sh", text)
    for hook in (DANGER, PUSH, COMMIT, "commit-gate"):
        code = run(f"{old}/hooks/{hook}.sh", {"tool_name": "Bash", "tool_input": {"command": "ls"}}, old, {"CCK_TEST_FIRST": "strict"})
        report(code == 2, f"{hook} without the {missing} blocks instead of missing everything" + ("" if code == 2 else f" — exit {code}"))
shutil.rmtree(old, ignore_errors=True)

print(f"\ntest-guard-hooks: {failed} failed" if failed else "\ntest-guard-hooks: all passed")
sys.exit(1 if failed else 0)
PY
