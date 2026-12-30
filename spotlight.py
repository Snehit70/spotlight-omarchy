#!/usr/bin/env python3
"""Data side of the Spotlight plugin. Every command prints one JSON value.

  start            recent files, books and app usage; refreshes a stale file index
  files QUERY      fuzzy file search over the index
  preview PATH     text head, folder listing or a rendered first page
  web QUERY        Helium bookmarks and history (recent pages without a query)
  used APP_ID      count an app launch
  clip INDEX MD5   copy that clipboard entry and paste it ("copy" after: no paste)
"""
import calendar, fcntl, hashlib, itertools, json, mimetypes, os, re, signal, sqlite3, stat, subprocess, sys, time
import xml.etree.ElementTree as ET
from pathlib import Path
from urllib.parse import quote, unquote, urlparse

HOME = Path.home()
CACHE = Path(os.environ.get("XDG_CACHE_HOME") or HOME / ".cache") / "snehit-spotlight"
STATE = Path(os.environ.get("XDG_STATE_HOME") or HOME / ".local/state") / "snehit-spotlight"
INDEX = CACHE / "files.txt"
USAGE = STATE / "usage.json"
LIBRARY = Path(os.environ.get("ROFI_BOOKS_LIBRARY") or HOME / "library")
BOOK_COVERS = Path(os.environ.get("ROFI_BOOKS_CACHE") or HOME / ".cache/rofi-books")
CLIPS = HOME / ".local/state/omarchy/clipboard-history.json"
HELIUM = Path(os.environ.get("XDG_CONFIG_HOME") or HOME / ".config") / "net.imput.helium"
EXCLUDE = ["node_modules", ".git", "Android", "go/pkg", "venv", "site-packages", "__pycache__", "target"]
RECENT_DIRS = ["Downloads", "Documents", "Pictures", "Videos", "Music", "Desktop", "library"]
IMAGE = {".png", ".jpg", ".jpeg", ".gif", ".webp", ".svg", ".bmp"}
INDEX_MAX_AGE = 120
MAX_PREVIEWS = 200


def file_row(path):
    path = str(path)
    is_dir = path.endswith("/")
    path = path.rstrip("/")
    parent = os.path.dirname(path)
    home = str(HOME)
    if parent == home or parent.startswith(home + "/"):
        parent = "~" + parent[len(home):]
    image = Path(path).suffix.lower() in IMAGE
    return {"path": path, "name": os.path.basename(path), "dir": parent, "folder": is_dir, "image": path if image else ""}


def refresh_index():
    try:
        if time.time() - INDEX.stat().st_mtime < INDEX_MAX_AGE:
            return
    except OSError:
        pass
    subprocess.Popen([sys.executable, __file__, "index"], start_new_session=True,
                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def build_index():
    CACHE.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = CACHE / "files.new"
    cmd = ["fd", "--type", "f", "--type", "d", "--absolute-path"]
    for name in EXCLUDE:
        cmd += ["-E", name]
    with open(CACHE / "lock", "w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            return  # another scan is running
        try:
            with open(tmp, "wb") as out:
                # 1 only means some folder was unreadable; anything else is a partial scan.
                code = subprocess.run(cmd + [".", str(HOME)], stdout=out, stderr=subprocess.DEVNULL, timeout=60).returncode
            if code in (0, 1) and tmp.stat().st_size:
                tmp.replace(INDEX)
        except subprocess.TimeoutExpired:
            pass
        for old in sorted(CACHE.glob("[!p]*.png"), key=lambda p: p.stat().st_mtime, reverse=True)[MAX_PREVIEWS:]:
            old.unlink(missing_ok=True)
        for part in CACHE.glob("part-*.png"):  # left by previews stopped midway
            try:
                if time.time() - part.stat().st_mtime > 60:
                    part.unlink()
            except OSError:
                pass


def recent_files(limit=40):
    seen = {}

    def add(path, when):
        if when > seen.get(path, 0):
            seen[path] = when

    # Files opened through desktop apps.
    try:
        marks = list(ET.parse(HOME / ".local/share/recently-used.xbel").getroot().iter("bookmark"))
    except (OSError, ET.ParseError):
        marks = []
    for mark in marks:
        try:
            url = urlparse(mark.get("href", ""))
            stamp = max(mark.get("visited", ""), mark.get("modified", ""))[:19]
            if url.scheme == "file":
                add(unquote(url.path), calendar.timegm(time.strptime(stamp, "%Y-%m-%dT%H:%M:%S")))
        except ValueError:
            pass

    # Files that appeared or changed in the everyday folders.
    def scan(folder, depth):
        try:
            entries = list(os.scandir(folder))
        except OSError:
            return
        for entry in entries:
            if entry.name.startswith(".") or entry.name in EXCLUDE:
                continue
            try:
                if entry.is_file():
                    info = entry.stat()
                    # Phones and archives can carry a wrong, even future, mtime.
                    add(entry.path, min(info.st_mtime, info.st_ctime))
                elif depth and entry.is_dir(follow_symlinks=False):
                    scan(entry.path, depth - 1)
            except OSError:
                pass

    scan(HOME, 0)
    for name in RECENT_DIRS:
        scan(HOME / name, 1)
    paths = sorted(seen, key=seen.get, reverse=True)
    return [file_row(p) for p in itertools.islice(filter(os.path.isfile, paths), limit)]


def book_title(name):
    title = Path(name).stem
    title = title.split(" -- ")[0]
    title = re.sub(r"\((Z-Library|z-lib\.org|\d+)\)", "", title, flags=re.I)
    title = title.replace("_", " ")
    title = re.sub(r"(?<=[a-z])-(?=[a-z])", " ", title)
    return re.sub(r"\s+", " ", title).strip() or name


def books():
    rows = []
    for folder, dirs, files in os.walk(LIBRARY):
        dirs[:] = [d for d in dirs if not d.startswith(".")]
        for name in files:
            ext = Path(name).suffix.lower()
            if ext not in (".pdf", ".epub"):
                continue
            path = os.path.join(folder, name)
            cover = BOOK_COVERS / (hashlib.md5(os.fsencode(path)).hexdigest() + ".png")
            shelf = os.path.relpath(folder, LIBRARY).split(os.sep)[0]
            rows.append({"path": path, "title": book_title(name), "format": ext[1:].upper(),
                         "shelf": "" if shelf == "." else shelf, "cover": str(cover) if cover.exists() else ""})
    return sorted(rows, key=lambda r: r["title"].lower())


def load_usage():
    try:
        data = json.loads(USAGE.read_text())
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def usage():
    """App id to a 0-15 habit score that halves every 30 unused days."""
    now = time.time()
    try:
        return {app: min(15, u["n"]) * 0.5 ** ((now - u["t"]) / 86400 / 30) for app, u in load_usage().items()}
    except (TypeError, KeyError):
        return {}


def used(app):
    data = load_usage()
    data[app] = {"n": min(15, data.get(app, {"n": 0})["n"] + 1), "t": int(time.time())}
    STATE.mkdir(parents=True, exist_ok=True)
    tmp = USAGE.with_suffix(f".{os.getpid()}")
    tmp.write_text(json.dumps(data))
    tmp.replace(USAGE)


def files(query, limit=30):
    query = query.strip().lower()
    if not query:
        return recent_files()
    if not INDEX.exists():
        refresh_index()
        while not INDEX.exists():  # a newer query, or the time limit in main, ends this
            time.sleep(0.05)
    words = query.split()

    def grep(pattern, *flags):
        out = subprocess.run(["rg", "-i", "--no-config", *flags, "-e", pattern, str(INDEX)], capture_output=True).stdout
        return out.decode("utf-8", "replace").splitlines()

    def literal(pattern, *flags):
        return [p for p in grep(pattern, *flags) if all(w in p.lower() for w in words)]

    # File names first, then whole paths. Only when neither matches, allow gaps
    # between the letters of a word in the name, and let fzf order what is left.
    longest = max(words, key=len)
    # One letter is in nearly every name, so there it has to come first.
    paths = literal(("/" if len(longest) == 1 else "") + re.escape(longest) + "[^/]*/?$")
    if len(paths) < limit:
        paths = list(dict.fromkeys(paths + literal(longest, "-F", "-m", "20000")))
    if not paths and len(longest) > 3:
        loose = grep("[^/]*".join(re.escape(c) for c in longest) + "[^/]*/?$", "-m", "20000")
        out = subprocess.run(["fzf", "--delimiter=/", "--nth=-1,-2", "--filter", query], input="\n".join(loose).encode(),
                             stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                             env={**os.environ, "FZF_DEFAULT_OPTS": ""}).stdout
        paths = out.decode("utf-8", "replace").splitlines()[:400]

    # Names beat folders, and shallow beats deep.
    def rank(path):
        name = os.path.basename(path.rstrip("/")).lower()
        stem = name.rsplit(".", 1)[0]
        tier = 0 if query in (name, stem) else 1 if name.startswith(query) else 2 if query in name \
            else 3 if all(w in name for w in words) else 4
        return (tier, path.rstrip("/").count("/") if tier < 4 else 0)

    rows = []
    for path in sorted(paths, key=rank):
        if os.path.exists(path):
            rows.append(file_row(path))
            if len(rows) == limit:
                break
    return rows


def size_text(n):
    for unit in ("B", "KB", "MB", "GB"):
        if n < 1024 or unit == "GB":
            return f"{n:.0f} {unit}" if unit == "B" or n >= 10 else f"{n:.1f} {unit}"
        n /= 1024


def first_page(path, version):
    """A PDF's first page as a cached PNG, or "" when it cannot be drawn."""
    CACHE.mkdir(parents=True, exist_ok=True, mode=0o700)
    png = CACHE / (hashlib.md5(os.fsencode(f"{path}{version}")).hexdigest() + ".png")
    if not png.exists():
        # Drawn under another name, so an interrupted run never passes for a page.
        part = CACHE / f"part-{os.getpid()}"
        done = subprocess.run(["pdftoppm", "-f", "1", "-l", "1", "-singlefile", "-scale-to", "900", "-png", path, str(part)],
                              stderr=subprocess.DEVNULL)
        if done.returncode or not Path(f"{part}.png").exists():
            Path(f"{part}.png").unlink(missing_ok=True)
            return ""
        Path(f"{part}.png").replace(png)
    return str(png)


def preview(path):
    result = {"text": "No preview", "image": "", "size": "", "when": ""}
    try:
        info = os.stat(path)
        result["when"] = time.strftime("%-d %b %Y, %H:%M", time.localtime(info.st_mtime))
        if stat.S_ISDIR(info.st_mode):
            names = sorted(e.name + ("/" if e.is_dir() else "") for e in os.scandir(path) if not e.name.startswith("."))
            return {**result, "text": "\n".join(names[:60]) or "Empty folder", "size": f"{len(names)} item{'s' * (len(names) != 1)}"}
        if not stat.S_ISREG(info.st_mode):
            return result
        result["size"] = size_text(info.st_size)
        ext = Path(path).suffix.lower()
        if ext in IMAGE:
            result["image"] = path
        elif ext == ".pdf":
            result["image"] = first_page(path, info.st_mtime_ns)
        else:
            with open(path, "rb") as f:
                head = f.read(4000)
            result["text"] = mimetypes.guess_type(path)[0] or "No preview" if b"\0" in head else head.decode("utf-8", "replace")
    except OSError:
        pass
    return result


def web(query="", limit=60):
    words = query.lower().split()
    try:
        profile = json.loads((HELIUM / "Local State").read_text())["profile"]["last_used"] or "Default"
    except (OSError, ValueError, KeyError, TypeError):
        profile = "Default"
    folder, rows, seen = HELIUM / profile, [], set()

    def add(title, url, label):
        # One row per page: search results and trackers differ only by query.
        try:
            key = (title or url, urlparse(url).netloc)
        except ValueError:
            return
        if url.startswith(("http://", "https://")) and key not in seen and url not in seen:
            seen.update((key, url))
            rows.append({"title": (title or url)[:300], "url": url, "label": label})

    def walk(node):
        if node.get("type") == "url":
            title, url = str(node.get("name") or ""), str(node.get("url") or "")
            if all(w in (title + " " + url).lower() for w in words):
                add(title, url, "Bookmark")
        for child in node.get("children") or []:
            walk(child)

    if words:
        try:
            for node in json.loads((folder / "Bookmarks").read_text())["roots"].values():
                if isinstance(node, dict):
                    walk(node)
        except (OSError, ValueError, KeyError, TypeError, AttributeError):
            pass
    # Helium keeps the database locked while it runs; immutable reads past the lock.
    where = " AND ".join(["hidden = 0"] + ["instr(lower(coalesce(title, '') || ' ' || url), ?) > 0"] * len(words))
    # Chromium counts microseconds since 1601. A visit is worth less as it ages.
    order = "last_visit_time DESC" if not words else \
        "(visit_count + 2 * typed_count) / (1 + (strftime('%s','now') + 11644473600 - last_visit_time / 1000000) / 604800.0) DESC"
    try:
        db = sqlite3.connect(f"file:{quote(str(folder / 'History'))}?mode=ro&immutable=1", uri=True)
        db.create_function("lower", 1, str.lower, deterministic=True)  # SQLite's own is ASCII only
        try:
            for title, url in db.execute(f"SELECT title, url FROM urls WHERE {where} ORDER BY {order} LIMIT 300", words):
                add(title or "", url, "History")
        finally:
            db.close()
    except sqlite3.Error:
        pass
    return rows[:limit]


def clip(index, digest, *only_copy):
    """The entry the user saw. A newer copy may have moved it, so check its content."""
    entries = json.loads(CLIPS.read_text())
    for i in sorted(range(len(entries)), key=lambda i: abs(i - int(index))):
        entry = entries[i]
        text = entry.get("text") if isinstance(entry, dict) and entry.get("type") == "text" else None
        if isinstance(text, str) and hashlib.md5(text.encode("utf-8", "replace")).hexdigest() == digest:
            subprocess.run(["wl-copy"], input=text.encode("utf-8", "replace"), check=True)
            if not only_copy:
                time.sleep(0.15)
                subprocess.run(["wtype", "-M", "shift", "-k", "Insert", "-m", "shift"])
            return


def main():
    command, args = sys.argv[1], sys.argv[2:]
    # "index", "used" and "clip" start detached, already leading a session of their own.
    if command not in ("index", "used", "clip"):
        # A superseded or stuck run must take rg, fzf or pdftoppm down with it.
        os.setpgid(0, 0)
        for sig in (signal.SIGTERM, signal.SIGALRM):
            signal.signal(sig, lambda *_: os.killpg(0, signal.SIGKILL))
        signal.alarm(10)
    if command == "index":
        return build_index()
    if command == "used":
        return used(args[0])
    if command == "clip":
        return clip(*args)
    if command == "start":
        refresh_index()
        result = {"recent": recent_files(), "books": books(), "usage": usage()}
    else:
        args = [a[:4096] for a in args]
        result = {"files": files, "preview": preview, "web": web}[command](*args)
    print(json.dumps(result))


if __name__ == "__main__":
    main()
