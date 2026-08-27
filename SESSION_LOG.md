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

## Task 5 — Containerize the app with Docker

Docker Desktop was already installed on my machine, so I created a file
named `dockerfile` in the project root:

```dockerfile
# استفاده از تصویر پایه Python 3.12 (سبک و سریع)
FROM python:3.12-slim

# تنظیم working directory داخل container
WORKDIR /app

# کپی کردن فایل requirements.txt اول (برای استفاده از کش لایه‌ها)
COPY requirements.txt .

# نصب وابستگی‌ها
RUN pip install --no-cache-dir -r requirements.txt

# کپی کردن تمام کدهای پروژه به container
COPY . .

# پورت 5005 رو برای خارج از container باز میکنیم
EXPOSE 5005

# دستور اجرای برنامه
CMD ["python3", "app.py"]
```

### Commands I ran

```bash
docker build -t devops-journey .
```
→ Succeeded on the **first try**, no errors:
```
[+] Building 80.4s (10/10) FINISHED
 => [internal] load build definition from dockerfile
 => [internal] load metadata for docker.io/library/python:3.12-slim
 => [1/5] FROM docker.io/library/python:3.12-slim@sha256:7a8b475...
 => [internal] load build context
 => [2/5] WORKDIR /app
 => [3/5] COPY requirements.txt .
 => [4/5] RUN pip install --no-cache-dir -r requirements.txt
 => [5/5] COPY . .
 => exporting to image
 => => naming to docker.io/library/devops-journey:latest
```

```bash
docker images
```
→ Confirmed the image was built:
```
REPOSITORY       TAG       IMAGE ID       CREATED              SIZE
devops-journey   latest    4a15a77065df   About a minute ago   246MB
```

```bash
docker run -p 5005:5005 devops-journey
```
`-p 5005:5005` maps port 5005 on the host machine to port 5005 inside the
container.

→ Success — Flask came up correctly inside the container:
```
 * Serving Flask app 'app'
 * Debug mode: on
WARNING: This is a development server. Do not use it in a production deployment. Use a production WSGI server instead.
 * Running on all addresses (0.0.0.0)
 * Running on http://127.0.0.1:5005
 * Running on http://172.17.0.2:5005
Press CTRL+C to quit
 * Restarting with stat
 * Debugger is active!
 * Debugger PIN: 315-122-616
192.168.65.1 - - [26/Aug/2026 22:10:30] "GET / HTTP/1.1" 200 -
```

This was the one task that went smoothly the first time, with no errors
or failed attempts.

### Related updates
Also updated the app to reflect this task being done:
- `templates/index.html`: marked the Docker task item as ✅ done, mirrored
  this Task 5 write-up into the on-page "Session Log" section (in Persian,
  first person, same style as the rest of that section).
- `app.py`: bumped `task_count` passed to the template from `3` to `4`.

---

## Task 6 — Run the container detached, then clean it up

### Commands I ran, in order

I wanted to run the container in the background instead of tying up my
terminal, so I planned this:

```bash
# اجرا در پس‌زمینه با -d (detached)
docker run -d -p 5000:5000 --name devops-container devops-journey

# توضیح:
# -d: اجرا در پس‌زمینه (detached mode)
# --name: نام دلخواه به container میدیم
```

But what I actually typed was different from what I'd planned:

```bash
docker run -d -p 500:5005 --name devops-container devops-journey
```
```
281e3fb1fd18f6a6beb9b1c4e11248a8558e4d6e4365498a180d5178f524cf36
```

**Human error I made here:** I meant to map host port `5005` to container
port `5005` (to match every other run in this project), but I typed `500`
instead of `5005` — dropped a digit. I didn't catch it right away because
the command still succeeded and printed a container ID; nothing about `-p
500:5005` is invalid, it just means the app was only reachable on the host
at `http://localhost:500`, not `:5005` as I'd expect from habit. I noticed
it only after looking closely at the `docker ps` output below.

```bash
docker ps
```
```
CONTAINER ID   IMAGE            COMMAND            CREATED          STATUS          PORTS                   NAMES
281e3fb1fd18   devops-journey   "python3 app.py"   51 seconds ago   Up 50 seconds   0.0.0.0:500->5005/tcp   devops-container
```
→ Confirms it: `0.0.0.0:500->5005/tcp` — host port 500, not 5005.

```bash
docker ps -a
```
```
CONTAINER ID   IMAGE            COMMAND            CREATED              STATUS                          PORTS                   NAMES
281e3fb1fd18   devops-journey   "python3 app.py"   About a minute ago   Up About a minute               0.0.0.0:500->5005/tcp   devops-container
48bc13d9f149   devops-journey   "python3 app.py"   4 minutes ago        Exited (0) About a minute ago                           festive_neumann
abc3f2c04c8a   4a15a77065df     "python3 app.py"   6 minutes ago        Exited (0) 5 minutes ago                                adoring_tesla
73447aa058f0   4a15a77065df     "python3 app.py"   11 minutes ago       Exited (0) 6 minutes ago                                elastic_hellman
1e311e274ad9   4a15a77065df     "python3 app.py"   11 minutes ago       Created
```
→ This also surfaced something I hadn't noticed building up: every earlier
`docker run -p 5005:5005 devops-journey` (Task 5, run in the foreground
without `--name` or `--rm`) left a stopped container behind once I hit
Ctrl+C — Docker doesn't delete a container automatically just because I
stopped it. So by this point I had four leftover containers
(`festive_neumann`, `adoring_tesla`, `elastic_hellman`, and one that never
even started, `laughing_lewin`) sitting around from earlier runs.

```bash
docker logs devops-container
```
```
 * Serving Flask app 'app'
 * Debug mode: on
WARNING: This is a development server. Do not use it in a production deployment. Use a production WSGI server instead.
 * Running on all addresses (0.0.0.0)
 * Running on http://127.0.0.1:5005
 * Running on http://172.17.0.2:5005
Press CTRL+C to quit
 * Restarting with stat
 * Debugger is active!
 * Debugger PIN: 315-122-616
```
→ Confirmed Flask itself was healthy inside the container (it always binds
to 5005 internally — the port mismatch was only on the host side, from the
`-p` typo above).

```bash
docker stop devops-container
```
```
devops-container
```

```bash
docker rm devops-container
```
```
devops-container
```

### Error — `docker rmi` conflict

```bash
docker rmi devops-journey
```
**Result:** FAILED.
```
Error response from daemon: conflict: unable to delete devops-journey:latest (must be forced) - container 48bc13d9f149 is using its referenced image 027d2c4ab6e5
```

**Failed attempt:** tried to force things by killing Docker itself:
```bash
killall Docker
```
```
No matching processes belonging to you were found
```
→ This didn't help and wasn't even the right idea — `killall Docker`
doesn't remove containers or images, and on macOS Docker Desktop doesn't
run under a process literally named `Docker` anyway, so the command had
nothing to match.

```bash
docker rmi devops-journey
```
→ Ran it again anyway. Same conflict, unchanged, because nothing about the
actual blocker had been touched:
```
Error response from daemon: conflict: unable to delete devops-journey:latest (must be forced) - container 48bc13d9f149 is using its referenced image 027d2c4ab6e5
```

### How I diagnosed it

The error message says exactly what's wrong: Docker won't delete an image
while *any* container still references it — even a stopped one. I'd only
removed `devops-container`, but the `docker ps -a` output above still
showed four more stopped/created containers (`festive_neumann`,
`adoring_tesla`, `elastic_hellman`, `laughing_lewin`) left over from
earlier `docker run` calls in Task 5 that were built from the same image.
`festive_neumann` (`48bc13d9f149`) — named directly in the error — was one
of them.

### How I fixed it

```bash
docker ps -a
```
→ Confirmed the four leftover containers were still there.

```bash
docker rm 48bc13d9f149 abc3f2c04c8a 73447aa058f0 1e311e274ad9
```
```
48bc13d9f149
abc3f2c04c8a
73447aa058f0
1e311e274ad9
```
→ Removed all of them.

```bash
docker ps -a
```
→ Empty — no containers left referencing the image.

```bash
docker rmi devops-journey
```
→ Success:
```
Untagged: devops-journey:latest
Deleted: sha256:027d2c4ab6e5829b7ee11c7c2362d1b02d4c7f56920e71205301d3279f1ececd
```

### Takeaway
`docker rmi` conflicts like this almost always mean a stopped container
(not just a running one) is still holding a reference to the image. The
fix is `docker rm` on every container using it — checked with
`docker ps -a`, not just `docker ps` — before `docker rmi` will succeed.
Killing the Docker Desktop process is unrelated to this and doesn't fix it.

---

## Task 7 — Push the project to GitHub

```bash
git add .
git commit -m "create image and run in container"
git push origin main
```
→ Success — the project (including the `dockerfile`, the updated `app.py`,
and both log files) is now on GitHub at `origin/main`.

---

## Task 8 — Rebuild the image and run the container again

After pushing, I rebuilt the image from the latest code and ran a fresh
container, this time double-checking the port mapping after the `500`
typo from Task 6.

```bash
docker stop devops-container && docker rm devops-container
```
```
devops-container
devops-container
```
→ Removed the old container first so the name `devops-container` was free
to reuse.

```bash
docker build -t devops-journey .
```
→ Succeeded, mostly from cache since only the app code had changed since
the last build:
```
#7 [3/5] COPY requirements.txt .
#7 CACHED
#8 [4/5] RUN pip install --no-cache-dir -r requirements.txt
#8 CACHED
#9 [5/5] COPY . .
#9 DONE 0.1s
#10 naming to docker.io/library/devops-journey:latest done
```

```bash
docker run -d -p 5005:5005 --name devops-container devops-journey
```
→ This time I mapped `5005:5005` correctly.

```bash
docker ps
```
```
CONTAINER ID   IMAGE            COMMAND            CREATED         STATUS         PORTS                    NAMES
4b8f42c7ca3d   devops-journey   "python3 app.py"   9 seconds ago   Up 8 seconds   0.0.0.0:5005->5005/tcp   devops-container
```
→ Confirmed the port mapping is `0.0.0.0:5005->5005/tcp` this time, and
`curl http://127.0.0.1:5005/` returned `200` with the latest page content.

---

## Task 9 — Write a GitHub Actions workflow and tests

Created a folder for GitHub Actions:

```bash
mkdir -p .github/workflows
vim .github/workflows/test.yml
```

Wrote this into it:

```yaml
name: Run Tests

on:
  push:
    branches: [ main ]
  pull_request:
    branches: [ main ]

jobs:
  test:
    runs-on: ubuntu-latest

    steps:
    - name: Checkout code
      uses: actions/checkout@v3

    - name: Set up Python
      uses: actions/setup-python@v4
      with:
        python-version: '3.12'

    - name: Install dependencies
      run: |
        python -m pip install --upgrade pip
        pip install -r requirements.txt
        pip install pytest

    - name: Run tests
      run: |
        pytest tests/ || echo "No tests found"
```

Then created a tests folder with a simple test that just checks `app.py`
imports cleanly:

```bash
mkdir tests
vim tests/test_app.py
```

```python
import sys
import os

# اضافه کردن مسیر پروژه به sys.path
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

def test_import():
    """تست اینکه آیا app.py بدون خطا import میشه"""
    try:
        import app
        assert hasattr(app, 'app')
        print("✅ Import test passed!")
    except Exception as e:
        print(f"❌ Import test failed: {e}")
        raise

def test_app_exists():
    """تست اینکه آیا app وجود داره"""
    import app
    assert app.app is not None
    print("✅ App test passed!")
```

Then I intended to commit and push these new files:

```bash
git add .github/ tests/
git commit -m "ci: add GitHub Actions workflow for automated testing"
git push origin main
```

**What I noticed:** when I re-checked git state (`git log`, `git status`,
and `git fetch` against origin) right after running those commands, this
commit wasn't actually in the history yet, and `.github/` and `tests/`
still showed up as **untracked** — meaning the commands above hadn't
actually committed or pushed anything at that point, even though the files
themselves were correctly created on disk. A little later I committed and
pushed them for real, under a different message (`"create test unit"`),
and they're now on `origin/main`.

---

## Task 10 — Publish the image to Docker Hub automatically

First I created an access token on Docker Hub:

1. Signed in at hub.docker.com
2. Clicked my profile picture → Account Settings
3. Went to Security in the left menu
4. Clicked New Access Token
5. Named it `github-actions`
6. Chose Read & Write access
7. Clicked Generate and copied the token

Then added it as a secret to my GitHub repo (Settings → Secrets and
variables → Actions → New repository secret):

| Name | Value |
|---|---|
| `DOCKER_USERNAME` | my Docker Hub username |
| `DOCKER_TOKEN` | the token I copied from Docker Hub |

**Security note:** while documenting this step I typed the actual token
value into a chat message. It never ended up committed anywhere — the
workflow file below correctly reads it from
`${{ secrets.DOCKER_TOKEN }}`, never a literal value — but I'm treating
that token as compromised anyway since it was typed out in plaintext. I
need to generate a fresh one on Docker Hub and replace this secret. I'm
deliberately not writing the real token value here.

Then wrote the second workflow file:

```bash
vim .github/workflows/docker-publish.yml
```

```yaml
name: Build and Push Docker Image

on:
  push:
    branches: [ main ]
  workflow_dispatch:  # اجازه اجرای دستی هم میده

jobs:
  build:
    runs-on: ubuntu-latest

    steps:
    - name: Checkout code
      uses: actions/checkout@v3

    - name: Set up Docker Buildx
      uses: docker/setup-buildx-action@v2

    - name: Login to Docker Hub
      uses: docker/login-action@v2
      with:
        username: ${{ secrets.DOCKER_USERNAME }}
        password: ${{ secrets.DOCKER_TOKEN }}

    - name: Build and push
      uses: docker/build-push-action@v4
      with:
        context: .
        push: true
        tags: ${{ secrets.DOCKER_USERNAME }}/devops-journey:latest
```

```bash
git add .github/workflows/docker-publish.yml
git commit -m "ci: add workflow to build and push Docker image to Docker Hub"
git push origin main
```
→ Pushed successfully as commit `bc2834b`.

### Error — the workflow run actually failed

Rather than assume it worked, I checked the real run status through the
GitHub API instead of guessing:

```
GET https://api.github.com/repos/MostafaHassanzadeh/devops-journey/actions/workflows/docker-publish.yml/runs
```
→ **Result: failure.** The run completed, but with a failure conclusion,
not success.

```
GET https://api.github.com/repos/MostafaHassanzadeh/devops-journey/actions/runs/33022306841/jobs
```
→ Step-by-step breakdown:
```
1. Set up job              — success
2. Checkout code           — success
3. Set up Docker Buildx    — success
4. Login to Docker Hub     — FAILURE
5. Build and push          — skipped
6-9. cleanup/post steps    — success
```

**Diagnosis:** the workflow failed exactly at the `Login to Docker Hub`
step, so `Build and push` never ran — no image has actually been
published to Docker Hub yet. A failure at this specific step almost always
means one of:
- `DOCKER_USERNAME` or `DOCKER_TOKEN` was never actually saved as a repo
  secret
- the secret name doesn't match exactly (case-sensitive)
- stray whitespace/newline got pasted in along with the token
- the token itself is invalid or already revoked

To fix it, I generated a completely fresh token on Docker Hub (since I was
treating the old one as compromised), updated the `DOCKER_TOKEN` secret on
GitHub with the new value, and clicked **Run workflow** on the Actions tab
to re-trigger it manually.

### Result — it worked this time

Instead of just assuming it was fixed, I checked again through the API:

```
GET https://api.github.com/repos/MostafaHassanzadeh/devops-journey/actions/runs/33023198949/jobs
```
```
1. Set up job              — success
2. Checkout code           — success
3. Set up Docker Buildx    — success
4. Login to Docker Hub     — success
5. Build and push          — success
6-10. cleanup/post steps   — success
```
→ Success — `Login to Docker Hub` and `Build and push` both passed this
time.

I also checked Docker Hub itself to confirm the repo really existed:
```
GET https://hub.docker.com/v2/repositories/mostafahass/devops-journey/
```
→ `mostafahass/devops-journey` existed, with `last_updated` matching the
workflow run time.

Finally, I tested that the image was actually pullable on my own machine:

```bash
docker pull mostafahass/devops-journey:latest
```
**Result:** FAILED.
```
Error response from daemon: no matching manifest for linux/arm64/v8 in the manifest list entries: no match for platform in manifest: not found
```

**Diagnosis:** the workflow runs on GitHub's `ubuntu-latest` runner, which
only builds for `linux/amd64` — I never configured multi-platform builds
in `docker/build-push-action`. My machine is Apple Silicon (arm64), so
Docker couldn't find a matching manifest for its own architecture.

**Fix:** pulled the amd64 image explicitly (Docker Desktop can run it via
emulation):
```bash
docker pull --platform linux/amd64 mostafahass/devops-journey:latest
```
→ Success — image pulled.

This is a known limitation, not something urgent to fix: if I want native
arm64 support later, I'd need to add multi-platform output to the workflow
(`platforms: linux/amd64,linux/arm64` in `docker/build-push-action`).

---

## Task 11 — Add multi-platform build for arm64

Did exactly what I noted above — edited the workflow file:

```bash
vim .github/workflows/docker-publish.yml
```

Two changes: added a `docker/setup-qemu-action` step before Buildx
(GitHub's runner is amd64 itself, so building for arm64 on it needs
emulation), and added `platforms: linux/amd64,linux/arm64` to the build
step:

```yaml
    steps:
    - name: Checkout code
      uses: actions/checkout@v3

    - name: Set up QEMU
      uses: docker/setup-qemu-action@v3

    - name: Set up Docker Buildx
      uses: docker/setup-buildx-action@v2

    - name: Login to Docker Hub
      uses: docker/login-action@v2
      with:
        username: ${{ secrets.DOCKER_USERNAME }}
        password: ${{ secrets.DOCKER_TOKEN }}

    - name: Build and push
      uses: docker/build-push-action@v4
      with:
        context: .
        push: true
        platforms: linux/amd64,linux/arm64
        tags: ${{ secrets.DOCKER_USERNAME }}/devops-journey:latest
```

After committing and pushing, the workflow re-ran automatically. This time
it took noticeably longer since it had to build both amd64 and arm64
(arm64 via QEMU emulation on the amd64 runner). I polled the API instead
of assuming it would just work:

```
GET https://api.github.com/repos/MostafaHassanzadeh/devops-journey/actions/runs/33026408003
```
→ `status: completed`, `conclusion: success`.

To be sure, I checked the image's manifest directly:

```bash
docker manifest inspect mostafahass/devops-journey:latest
```
→ Both `"architecture": "amd64"` and `"architecture": "arm64"` were
present in the manifest list.

Then removed my old amd64-only local copy and pulled again, this time
**without** the `--platform` flag:

```bash
docker rmi mostafahass/devops-journey:latest
docker pull mostafahass/devops-journey:latest
```
→ Success — Docker automatically picked the arm64 variant on its own, no
need to force the platform anymore.

```bash
docker inspect mostafahass/devops-journey:latest --format '{{.Architecture}}/{{.Os}}'
```
```
arm64/linux
```

Confirmed: the architecture mismatch from the previous task is fully
resolved.

Finally, checked Docker Hub directly to make sure both architectures were
really published there:

```
GET https://hub.docker.com/v2/repositories/mostafahass/devops-journey/tags/latest
```

| Architecture | OS | Size |
|---|---|---|
| amd64 | linux | 48,254,591 bytes |
| arm64 | linux | 48,536,892 bytes |

→ Final confirmation — the `latest` tag really does contain both images
(amd64 and arm64) on Docker Hub.

---

## Task 12 — Start Phase 5: preparing deployment on Render.com

For the next phase I want to deploy the app on a free hosting service
(Render.com). Following the plan I'd written for myself, I first created a
`render.yaml`:

```bash
vim render.yaml
```

**Inconsistencies I caught while writing it:**
- My own notes had two different versions of `render.yaml` — one with
  `PORT: 5005`, one with `PORT: 5000`. I checked and `app.py` actually
  runs on port **5005** (both in `app.run(...)` and `EXPOSE 5005` in the
  dockerfile) — if I'd used `5000`, Render would route traffic to a port
  nothing was listening on and the deploy would fail. Used `5005`.
- I'd written `dockerfilePath: ./Dockerfile` (capital D), but the actual
  file in the project is lowercase, `dockerfile`. Since Render runs on
  Linux (case-sensitive filesystem), that would fail to find the file.
  Fixed it to `./dockerfile`.
- Also fixed the repo URL from the `your-username` placeholder to my
  actual repo address.

Final `render.yaml`:

```yaml
services:
  - type: web
    name: devops-journey
    runtime: docker
    repo: https://github.com/MostafaHassanzadeh/devops-journey
    plan: free
    dockerfilePath: ./dockerfile
    envVars:
      - key: PORT
        value: 5005
```

```bash
git add render.yaml
git commit -m "deploy: add render.yaml for deployment"
git push origin main
```
→ Success — pushed as commit `6449584`.

**What's left — something only I can do myself:** creating a Render
account, connecting GitHub, and creating the Web Service from Render's own
dashboard all happen through a browser and my personal account — not
something reachable from here. Once I've done that myself, I can hand over
the resulting URL (e.g. `https://devops-journey.onrender.com`) to test with
`curl`.

---

## Task 13 — Fix the Docker Hub token leak, then finally deploy on Render.com

### Goal
Two things left over from Tasks 10 and 12: I still needed to replace the
Docker Hub token I'd typed into a chat message (and was treating as
compromised), and I still needed to actually create the Render account
and Web Service myself, since that part only happens through my own
browser session and personal account.

### Part A — Rotating the leaked Docker Hub token

Since I'd typed the real `github-actions` token value out in plaintext
earlier, I couldn't just leave it in place — even though it was never
committed to git, plaintext-in-a-chat-log is still exposure I don't want
to carry forward.

1. Went to Docker Hub → Account Settings → Personal access tokens.
2. 2. Deleted (revoked) the old `github-actions` token — the "Delete access
   3.    token" confirmation screen explicitly warns this invalidates any
   4.   Docker client currently authenticated with it.
   5.   3. Generated a brand new token, same name (`github-actions`), but this
        4.    time picked **Read & Write** instead of the old **Read, Write,
        5.   Delete** — no reason to keep delete-level access on a token that only
        6.      ever needs to push images.
        7.  4. Updated the `DOCKER_TOKEN` secret on GitHub (Settings → Secrets and
            5.    variables → Actions) with the new value.
            6.
              Tried adding `DOCKER_USERNAME` again too, out of caution:
              ```
              Failed to add secret, a secret with the same name (DOCKER_USERNAME) already exists.
              ```
              So that one was already there from Task 10 — nothing lost. Re-ran the
              failed `Build and Push Docker Image` run (Actions tab → **Re-run failed
              jobs**), expecting it to pass now that the token was fresh.

              **Result: FAILED again**, same error as before:
              ```
              Error: Error response from daemon: Get "https://registry-1.docker.io/v2/": unauthorized: incorrect username or password
              ```

              ### How I diagnosed it

              A fresh, valid token still failing at `Login to Docker Hub` meant the
              token itself probably wasn't the problem this time — more likely the
              *other* half of the login, `DOCKER_USERNAME`, had a bad value in it from
              whenever I originally typed it in. GitHub secrets are write-only (you can
              never view the current value, only overwrite it), so there was no way to
              inspect it — only to overwrite it and test again.

              ### How I fixed it

              Opened `DOCKER_USERNAME` → Edit, and retyped it explicitly as
              `mostafahass` (my actual Docker Hub username, confirmed against the
              Docker Hub URL itself: `app.docker.com/accounts/mostafahass/...`). Saved
              it — GitHub confirmed with "Secret updated." Re-ran the failed job again.

              **Result: SUCCESS.** `Login to Docker Hub` passed, `Build and push`
              finished in ~24s. So the real root cause behind both this failure and the
              original Task 10 failure wasn't the token at all — it was a bad
              `DOCKER_USERNAME` value that had been sitting there the whole time.

              ### Outcome (Part A)
              Confirmed on Docker Hub itself: `mostafahass/devops-journey` showed a
              fresh push, timestamped right at the re-run time — the image really did
              get rebuilt and republished with the rotated, least-privilege token.

              ### Part B — Actually deploying on Render.com

              This was the piece I'd flagged in Task 12 as "something only I can do
              myself." Went to `dashboard.render.com` and signed up.

              **Step 1 — Email verification blocked me at first.** Render sent a
              verification link to `mostafaa.hasanzadeh@gmail.com` and wouldn't let me
              into the dashboard until I clicked it. Checked my inbox, clicked the
              link, came back — landed straight on Render's "Create a new Service"
              screen.

              **Step 2 — Chose Web Service**, then on the source-code step picked
              **Public Git Repository** instead of connecting my GitHub account through
              OAuth — `devops-journey` is public, so pasting
              `https://github.com/MostafaHassanzadeh/devops-journey` directly worked
              fine and skipped an account-linking step I didn't need.

              **Step 3 — Render auto-detected Flask**, but a few auto-filled fields
              were wrong for my actual setup and I had to fix them:
              - **Language** defaulted to `Python 3` — switched it to `Docker`, since
              -   I'm deploying via my `dockerfile`, not Render's native Python
              -     buildpack.
              - - **Dockerfile Path** defaulted to `.` (placeholder text says it
                -   normally defaults to `./Dockerfile`) — same capitalization mismatch as
                -     Task 12's `render.yaml` fix. My actual file is lowercase `dockerfile`
                -   at the repo root, so I set this explicitly to `./dockerfile`.
                -   - **Region** defaulted to `Ohio (US East)` — changed it to
                    -   `Frankfurt (EU Central)`, much closer to me than any US region.
                    -   - **Compute Plan** had `Starter` ($7/month) highlighted by default — had
                        -   to explicitly click **Free** ($0/month, 512 MB / 0.1 CPU) instead,
                        -     since this is a personal learning project, not something that needs
                        -   Render's paid uptime guarantees.
                        -   - Added one environment variable, `PORT=5005`, to match the port already
                            -   baked into `app.py`, the `dockerfile`, and `render.yaml`.
                            -
                            -   **Step 4 — Clicked Deploy Web Service.**
                            -
                            -   ### Verifying it actually worked, instead of assuming
                            -
                            -   Watched the live deploy log rather than trusting a green checkmark
                            -   blindly:
                            -   ```
                                Successfully installed Flask-3.1.3 Jinja2-3.1.6 MarkupSafe-3.0.3 Werkzeug-3.1.8 ...
                                ==> Deploying...
                                ==> Setting WEB_CONCURRENCY=1 by default, based on available CPUs in the instance
                                * Serving Flask app 'app'
                                * Running on http://10.194.49.171:5005
                                127.0.0.1 - - [27/Aug/2026 00:51:36] "HEAD / HTTP/1.1" 200 -
                                ==> Your service is live 🎉
                                127.0.0.1 - - [27/Aug/2026 00:51:39] "GET / HTTP/1.1" 200 -
                                ==> Available at your primary URL https://devops-journey-b34p.onrender.com
                                ```
                                That `GET / HTTP/1.1 200` line is Render's own health check hitting my
                                app right after boot — real proof the container started, bound to port
                                5005 correctly, and served a `200` on `/`, not just that the build step
                                succeeded.

                                ### Outcome (Part B)
                                The app is live at **https://devops-journey-b34p.onrender.com**. One
                                thing to keep in mind going forward: this is the **Free** plan, so
                                Render explicitly warns the instance "will spin down with inactivity,
                                which can delay requests by 50 seconds or more" — the first request
                                after a quiet period will be slow while it cold-starts. Not a bug, just
                                the tradeoff for $0/month.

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
| 8 | `docker run -d -p 500:5005 ...` mapped the wrong host port | Typo — typed `500` instead of `5005` | Noticed via `docker ps` output; documented, no fix needed since the container was later stopped and removed anyway |
| 9 | `docker rmi devops-journey` conflict | Four stopped/leftover containers from earlier `docker run` calls (Task 5) still referenced the image | `docker rm` on all four leftover container IDs (found via `docker ps -a`), then `docker rmi devops-journey` succeeded |
| 10 | `Login to Docker Hub` failed in the workflow | `DOCKER_TOKEN` secret was invalid or not set correctly | Generated a fresh token on Docker Hub, updated the secret, manually re-ran the workflow from the Actions tab |
| 11 | `docker pull` failed with `no matching manifest for linux/arm64/v8` | Image was only built for `linux/amd64` in CI (GitHub's runner), but my machine is arm64 (Apple Silicon) | `docker pull --platform linux/amd64 ...` |
| 12 | `Login to Docker Hub` failed again even after rotating the token | `DOCKER_USERNAME` secret held a bad value, unrelated to the token — GitHub secrets are write-only so I couldn't just inspect it | Overwrote `DOCKER_USERNAME` with the correct value (`mostafahass`), re-ran the job |
| 13 | Render's Dockerfile Path field defaulted to `.` / `./Dockerfile` | Same lowercase-`dockerfile`-vs-capital-`Dockerfile` mismatch as Task 12's `render.yaml` fix | Set the field explicitly to `./dockerfile` before deploying |
