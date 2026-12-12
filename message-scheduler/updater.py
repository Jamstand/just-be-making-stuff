"""Auto-update from GitHub Releases.

Every copy of SendLater.exe, on any computer, checks the public releases of the
repository. When a newer build exists it downloads it, swaps the exe after the
app closes, and restarts it. Scheduled emails are kept (they live in %APPDATA%).
"""

import json
import os
import subprocess
import sys
import tempfile
import urllib.request

try:
    from _version import VERSION  # written by the build workflow
except ImportError:
    VERSION = 0  # running from source: never self-update

REPO = "Jamstand/just-be-making-stuff"
TAG_PREFIX = "sendlater-v"
ASSET = "SendLater.exe"
API = f"https://api.github.com/repos/{REPO}/releases?per_page=30"


def _get(url):
    req = urllib.request.Request(url, headers={"User-Agent": "SendLater-updater",
                                               "Accept": "application/vnd.github+json"})
    return urllib.request.urlopen(req, timeout=20)


def latest_release():
    """Return (version, download_url) of the newest SendLater release, or None."""
    with _get(API) as r:
        releases = json.load(r)
    best = None
    for rel in releases:
        tag = rel.get("tag_name", "")
        if rel.get("draft") or not tag.startswith(TAG_PREFIX):
            continue
        try:
            ver = int(tag[len(TAG_PREFIX):])
        except ValueError:
            continue
        url = next((a["browser_download_url"] for a in rel.get("assets", []) if a["name"] == ASSET), None)
        if url and (best is None or ver > best[0]):
            best = (ver, url)
    return best


def can_update():
    return getattr(sys, "frozen", False) and VERSION > 0


def check():
    """Return (version, url) if an update is available, else None. Never raises."""
    if not can_update():
        return None
    try:
        rel = latest_release()
    except Exception:
        return None
    return rel if rel and rel[0] > VERSION else None


def install(url):
    """Download the new exe, then swap it in after this process exits and restart."""
    exe = sys.executable
    new = exe + ".new"
    with _get(url) as r, open(new, "wb") as f:
        while chunk := r.read(1 << 16):
            f.write(chunk)
    if os.path.getsize(new) < 1_000_000:  # not a real build
        os.remove(new)
        raise RuntimeError("Downloaded update looks incomplete")
    bat = os.path.join(tempfile.gettempdir(), "sendlater_update.bat")
    with open(bat, "w") as f:
        f.write(f"""@echo off
:wait
timeout /t 2 /nobreak >nul
tasklist /fi "PID eq {os.getpid()}" | find "{os.getpid()}" >nul && goto wait
move /y "{new}" "{exe}" >nul
start "" "{exe}"
del "%~f0"
""")
    subprocess.Popen(["cmd", "/c", bat], creationflags=0x08000000)  # no console window
