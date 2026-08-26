# Session Log — DevOps Journey Setup

**Date:** 2026-08-27
**Environment:** macOS 26.2 (Tahoe), Apple Silicon (arm64), zsh, Homebrew

## Workflow note

I work on this project using **Vim and the terminal only** — I don't use
VS Code or any GUI editor at any point, and I intend to keep working this
way for the entire project.

---

## Task 1 — Create the Python virtual environment

### Goal
Create a `venv` in the project root with `python3 -m venv venv`.

### Commands I ran, in order

```bash
python3 -m venv venv
```
**Result:** FAILED.
```
Error: Command '['/Users/mostafa/Documents/github/devops-journey/venv/bin/python3.14', '-m', 'ensurepip', '--upgrade', '--default-pip']' returned non-zero exit status 1.
```
A `venv/` directory got partially created (bin/, include/, lib/, pyvenv.cfg) even though the command failed, because `ensurepip` fails *after* the base venv skeleton is laid down.

### How I diagnosed it — step by step

1. Checked that the venv folder existed but was incomplete:
   ```bash
   python3 --version; which python3; ls -la venv 2>/dev/null
   ```
   → Saw Python 3.14.7 from `/opt/homebrew/bin/python3`.

2. Re-ran the failing bootstrap step directly to get the full traceback:
   ```bash
   ./venv/bin/python3.14 -m ensurepip --upgrade --default-pip 2>&1 | tail -40
   ```
   → The root traceback pointed at pip's vendored `truststore` module:
   ```
   File ".../pip/_vendor/truststore/_macos.py", line 22, in <module>
       _mac_version_info = tuple(map(int, _mac_version.split(".")))
   ValueError: invalid literal for int() with base 10: ''
   ```
   pip was trying to build a truststore-based SSL context and needed the
   macOS version, but got an empty string.

3. Checked whether the OS reports its version correctly at the shell vs.
   inside Python:
   ```bash
   sw_vers -productVersion; python3 -c "import platform; print(repr(platform.mac_ver()))"
   ```
   → `sw_vers` returned `26.2` correctly, but `platform.mac_ver()` returned
   `('', ('', '', ''), '')` — empty. So the OS itself was fine; Python's
   `platform` module was the broken part.

4. **Failed attempt:** tried the known `SYSTEM_VERSION_COMPAT` workaround
   for Python/macOS version-string mismatches:
   ```bash
   SYSTEM_VERSION_COMPAT=0 python3 -c "import platform; print(repr(platform.mac_ver()))"
   ```
   → Still `('', ('', '', ''), '')`. Not the cause — ruled it out and moved on.

5. Dug deeper into why `platform.mac_ver()` was empty:
   ```bash
   python3 -m pip --version 2>&1 | head -5
   python3 -m pip config list 2>&1
   python3 -c "
   import platform, plistlib
   try:
       with open('/System/Library/CoreServices/SystemVersion.plist', 'rb') as f:
           print(plistlib.load(f))
   except Exception as e:
       print('err', e)
   "
   ```
   → This is where I found the real root cause:
   ```
   ImportError: dlopen(.../lib-dynload/pyexpat.cpython-314-darwin.so, 0x0002):
   Symbol not found: _XML_SetAllocTrackerActivationThreshold
   Referenced from: pyexpat.cpython-314-darwin.so
   Expected in: /usr/lib/libexpat.1.dylib
   ```
   The Homebrew-built `pyexpat` module for Python 3.14.7 was linked against
   a newer `libexpat` API than the one actually shipped on this macOS 26.2
   system. That breaks `plistlib` → breaks `platform.mac_ver()` → breaks
   pip's truststore SSL context → breaks `ensurepip` → breaks `venv`.

6. Confirmed the linkage:
   ```bash
   brew list --versions expat python@3.14
   otool -L /opt/homebrew/Cellar/python@3.14/3.14.7/Frameworks/Python.framework/Versions/3.14/lib/python3.14/lib-dynload/pyexpat.cpython-314-darwin.so
   ls -la /opt/homebrew/opt/expat/lib/
   ```
   → Confirmed: this was a broken Homebrew `python@3.14` bottle for this
   macOS version, not something wrong with my project.

### Fix attempts

**Failed attempt 1 — reinstall the same bottle:**
```bash
rm -rf venv && brew reinstall python@3.14
```
→ Poured the same prebuilt bottle again (`arm64_tahoe`). Verified it did
**not** fix anything:
```bash
python3 -c "import platform; print(platform.mac_ver())"
```
→ Still `('', ('', '', ''), '')`.

**Failed attempt 2 — build from source:**
```bash
brew reinstall --build-from-source python@3.14
```
→ The build itself failed during its own test suite:
```
FAILED (errors=1, skipped=2)
test test_time failed
test test_xml_etree failed (uncaught exception)
test test_xml_etree_c failed (uncaught exception)
make: *** [profile-run-stamp] Error 2
```
Even compiling from source on my machine hit the same underlying
`expat`/XML problem — that confirmed it's a system-level incompatibility
with this very new macOS release, not just a bad prebuilt bottle.

**Working fix — used `uv` instead of the broken Homebrew Python 3.14:**

Checked for alternative Python tooling first:
```bash
which uv pyenv 2>&1
brew list --versions pyenv 2>&1
```
→ Neither was installed.

Installed `uv`:
```bash
brew install uv
```
→ Succeeded (`uv` 0.12.6).

Created the venv with `uv` instead of `python3 -m venv`:
```bash
uv venv venv
```
→ `uv` automatically picked Homebrew's **Python 3.13.9** (unaffected by the
3.14 `pyexpat` bug) instead of the broken 3.14.

Verified the interpreter was healthy:
```bash
./venv/bin/python3 -c "import pyexpat, plistlib, platform; print('pyexpat OK'); print(platform.mac_ver())"
```
→ `pyexpat OK`, `('26.2', ('', '', ''), 'arm64')` — fixed.

`uv venv` doesn't install `pip` by default, so my normal `pip`-based
workflow needed one extra step:
```bash
source venv/bin/activate && python -m pip --version && python --version && deactivate
```
→ FAILED: `No module named pip`.

Fixed it by installing pip into the venv via `uv`:
```bash
source venv/bin/activate && uv pip install pip && python -m pip --version && python --version && deactivate
```
→ Success: `pip 26.2.1`, `Python 3.13.9`.

### Outcome
Ended up with a working venv at `venv/` with Python 3.13.9 and pip 26.2.1,
created via `uv` instead of the stock `python3 -m venv` (which is currently
broken on my machine for Python 3.14 due to a Homebrew/macOS-26 `libexpat`
mismatch).

---

## Task 2 — Ignore `venv/` in git

### Commands I ran

```bash
cat .gitignore
```
→ No top-level `.gitignore` existed yet.

```bash
ls -la
cat venv/.gitignore
```
→ Discovered `uv venv` automatically writes its own `venv/.gitignore`
containing a single `*`, which already excludes the entire directory from
git on its own.

```bash
git status
```
→ Confirmed the working tree was already clean — `venv/` was already fully
ignored, so no action was actually required at this point.

**Note:** I wrote this down instead of silently skipping it, since my ask
("add venv to .gitignore") was technically already satisfied.

Decided to add an explicit top-level `.gitignore` anyway, for clarity and
convention. Created `/Users/mostafa/Documents/github/devops-journey/.gitignore`:
```
venv/
__pycache__/
*.pyc
.env
```

---

## Task 3 — Run the Flask app (`python3 app.py`)

### Pre-check
```bash
ls -la
```
→ Found `app.py`, `requirements.txt`, and a `template/` directory I'd
already created earlier via Vim.

Read `app.py` and `requirements.txt` to remind myself what the app does
before running it — a minimal Flask app serving `/` via
`render_template('index.html', ...)` on port 5005.

```bash
source venv/bin/activate && python -m pip show flask 2>&1 | head -3
```
→ Flask 3.1.3 was already installed in the venv — no install step needed.

### Error 1 — port already in use

```bash
source venv/bin/activate && python3 app.py
```
**Result:** FAILED immediately.
```
Address already in use
Port 5005 is in use by another program.
```

**How I diagnosed it:**
```bash
lsof -nP -i :5005
```
→ Two existing `Python` processes (PIDs 23639, 23641) were already
listening on port 5005 — most likely a leftover from an earlier manual run
of the app I'd left running in another terminal pane (easy to do with a
Vim/terminal-only workflow).

**How I fixed it:**
Checked exactly what was on the port first, then:
```bash
kill 23639 23641 2>&1; sleep 1; lsof -nP -i :5005
```
→ Both PIDs had already exited on their own by the time `kill` ran
(`no such process`) — the port was free by the time I checked.

Restarted the app:
```bash
source venv/bin/activate && python3 app.py
```
→ Success — running on `http://127.0.0.1:5005` (Flask debug mode on,
reloader active).

### Error 2 — `TemplateNotFound: index.html`

Sanity-checked the running app:
```bash
curl -s http://127.0.0.1:5005/ | head -30
```
**Result:** FAILED — Werkzeug debugger page:
```
jinja2.exceptions.TemplateNotFound: index.html
```

**How I diagnosed it:**
```bash
ls -la template/
```
→ Found I'd named the templates directory `template` (**singular**), but
Flask's `render_template()` looks for a folder named `templates`
(**plural**) by convention. A naming mistake I made myself when creating
the folder in Vim.

**How I fixed it:**
```bash
git status --short
```
→ Confirmed everything (`template/`, `app.py`, `requirements.txt`,
`.gitignore`) was still untracked, so renaming was safe with no git history
to worry about.

```bash
mv template templates
```

Verified the fix (Flask's debug reloader picked up the change automatically):
```bash
sleep 1.5 && curl -s http://127.0.0.1:5005/ | head -20
```
→ Success — page rendered correctly (Persian/RTL "DevOps Journey" page).

---

## Task 4 — Add subtasks under each task title

### Clarification I needed to make for myself
My own request was ambiguous ("add all subtask in titles" — unclear which
file, and what "titles" meant). Instead of guessing and risking editing the
wrong file, I stopped and pinned down exactly what I meant: the 4 task
items in `templates/index.html`.

### Changes I made
Edited `templates/index.html`:
1. Added a `.subtasks` CSS rule (small, muted, indented list for RTL
   layout).
2. Added a `<ul class="subtasks">` with 4 relevant Persian sub-items under
   each of the 4 existing tasks:
   - راه‌اندازی محیط توسعه (Python + Git)
   - ایجاد مخزن گیت‌هاب
   - ساخت اولین وبسایت با Flask
   - کانتینری‌سازی با Docker (مرحله بعد)

### Verification
```bash
sleep 1 && curl -s http://127.0.0.1:5005/ | grep -A2 "subtasks" | head -20
```
→ Confirmed all four subtask lists render correctly under their parent
task titles.

---

## Summary of real errors I ran into

| # | Error | Cause | Fix |
|---|-------|-------|-----|
| 1 | `python3 -m venv venv` fails in `ensurepip` | Homebrew `python@3.14`'s `pyexpat` is linked against a `libexpat` symbol not present on macOS 26.2, breaking `plistlib` → `platform.mac_ver()` → pip's truststore SSL setup | Used `uv venv` instead, which selected the unaffected Homebrew Python 3.13, then `uv pip install pip` to add pip |
| 2 | `brew reinstall python@3.14` doesn't fix it | Same prebuilt bottle reinstalled, identical bug | (led me to try build-from-source instead) |
| 3 | `brew reinstall --build-from-source python@3.14` fails | System-level `expat`/XML incompatibility on this macOS 26.2 build, reproduced even during Python's own test suite | Abandoned Python 3.14 for this project; switched to `uv`-managed Python 3.13 |
| 4 | `SYSTEM_VERSION_COMPAT=0` workaround | Doesn't address the real cause (linker symbol mismatch, not version spoofing) | Ruled out, moved on |
| 5 | `uv venv` has no `pip` | `uv venv` is pip-less by default | `uv pip install pip` inside the activated venv |
| 6 | `Address already in use` on port 5005 | Stale/leftover Python process from an earlier manual run still bound to the port | Identified PIDs via `lsof -nP -i :5005`, killed them (found already exited), restarted app |
| 7 | `jinja2.exceptions.TemplateNotFound: index.html` | Templates folder was named `template` instead of Flask's required `templates` | `mv template templates` |
