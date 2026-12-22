"""Validated Markdown entries, revision checks, derived indexes, and startup context."""

from __future__ import annotations

import fcntl
import hashlib
import json
import os
import re
import stat
import subprocess
import tempfile
from contextlib import contextmanager
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from typing import Iterator

CST = timezone(timedelta(hours=8))
PROJECT_PATTERN = re.compile(r"[a-z0-9][a-z0-9_-]{0,63}\Z")
NAME_PATTERN = re.compile(r"[a-z0-9][a-z0-9_-]{0,79}\Z")
REVISION_PATTERN = re.compile(r"[0-9a-f]{64}\Z")
CONTROL_PATTERN = re.compile(r"[\x00-\x1f\x7f-\x9f]")
ENTRY_TYPES = ("user", "feedback", "project", "reference")
INDEX_MARKER = "<!-- agent-memory: derived index; do not edit manually -->\n"
STARTUP_MARKER = "<!-- agent-memory-startup:v2 -->"
MAX_ENTRIES = 2000
MAX_BODY_BYTES = 4096
SECRET_RULES = (
    ("bearer-token", re.compile(r"\bBearer\s+[A-Za-z0-9._/+=-]{12,}", re.I)),
    ("openai-key", re.compile(r"\bsk-[A-Za-z0-9_-]{12,}")),
    ("github-token", re.compile(r"\bgh[pousr]_[A-Za-z0-9_]{12,}")),
    ("aws-access-key", re.compile(r"\bAKIA[0-9A-Z]{16}\b")),
    ("private-key", re.compile(r"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----")),
    ("credential-assignment", re.compile(r"(?i)(TOKEN|SECRET|PASSWORD|API_KEY)\s*[:=]\s*['\"]?[A-Za-z0-9._/+=-]{12,}")),
)


class MemoryError(ValueError):
    """An invalid or unsafe memory operation; messages never contain secret values."""


def today() -> str:
    return datetime.now(CST).date().isoformat()


def memory_root() -> Path:
    # Resolve the root itself first: ~/.agent may be a persisted-directory symlink.
    return Path(os.path.realpath(os.environ.get("AGENT_MEMORY_DIR") or (Path.home() / ".agent/memory")))


def safe_path(root: Path, relative: str = "") -> Path:
    root = Path(os.path.realpath(root))
    parts = Path(relative).parts
    if Path(relative).is_absolute() or any(p in (".", "..") for p in parts):
        raise MemoryError("unsafe memory path")
    current = root
    for part in parts:
        current = current / part
        if current.is_symlink():
            raise MemoryError("symlink inside memory root")
    return current


def ensure_directory(root: Path, relative: str = "") -> Path:
    path = safe_path(root, relative)
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    current = root
    for part in Path(relative).parts:
        current = current / part
        current.mkdir(mode=0o700, exist_ok=True)
        if current.is_symlink() or not current.is_dir():
            raise MemoryError("unsafe memory directory")
    return path


def ensure_layout(root: Path) -> None:
    ensure_directory(root)
    for relative in ("global", "projects", "journal"):
        ensure_directory(root, relative)


@contextmanager
def locked(root: Path) -> Iterator[None]:
    ensure_layout(root)
    path = safe_path(root, ".memory.lock")
    fd = os.open(path, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, "a") as stream:
        if not stat.S_ISREG(os.fstat(stream.fileno()).st_mode):
            raise MemoryError("invalid memory lock")
        fcntl.flock(stream.fileno(), fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(stream.fileno(), fcntl.LOCK_UN)


def atomic_write(root: Path, relative: str, data: bytes) -> None:
    destination = safe_path(root, relative)
    ensure_directory(root, str(Path(relative).parent) if Path(relative).parent != Path(".") else "")
    fd, temporary = tempfile.mkstemp(prefix=".memory-tmp-", dir=destination.parent)
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        safe_path(root, relative)
        os.replace(temporary, destination)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def read_bytes(root: Path, relative: str) -> bytes:
    path = safe_path(root, relative)
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as stream:
        if not stat.S_ISREG(os.fstat(stream.fileno()).st_mode):
            raise MemoryError("memory entry is not a regular file")
        return stream.read()


def normalize_project(value: str) -> str:
    key = re.sub(r"[^a-z0-9_-]", "-", value.lower()).strip("-_")[:64].rstrip("-_")
    if not PROJECT_PATTERN.fullmatch(key):
        raise MemoryError("repository name cannot form a project key")
    return key


def resolve_project(cwd: str | Path | None) -> str | None:
    directory = os.path.expanduser(str(cwd or os.getcwd()))
    env = dict(os.environ, GIT_OPTIONAL_LOCKS="0", LC_ALL="C")

    def git(*args: str) -> subprocess.CompletedProcess:
        try:
            return subprocess.run(["git", "-C", directory, *args], env=env, capture_output=True,
                                  text=True, timeout=2, check=False)
        except (OSError, subprocess.TimeoutExpired):
            raise MemoryError("git project resolution failed") from None

    common = git("rev-parse", "--path-format=absolute", "--git-common-dir")
    if common.returncode == 128 and "not a git repository" in common.stderr:
        return None
    if common.returncode != 0:
        raise MemoryError("git common directory lookup failed")
    remote = git("remote", "get-url", "origin")
    url = remote.stdout.strip() if remote.returncode == 0 else ""
    if not url:
        remotes = git("remote")
        if remotes.returncode != 0:
            raise MemoryError("git remote lookup failed")
        names = remotes.stdout.splitlines()
        if names:
            first = git("remote", "get-url", names[0])
            if first.returncode != 0:
                raise MemoryError("git remote URL lookup failed")
            url = first.stdout.strip()
    if url:
        url = url.rstrip("/")
        if url.endswith(".git"):
            url = url[:-4]
        return normalize_project(re.split(r"[/:]", url)[-1])
    common_path = Path(common.stdout.strip())
    return normalize_project(common_path.parent.name if common_path.name == ".git" else common_path.name)


def validate_name(name: str) -> None:
    if not isinstance(name, str) or not NAME_PATTERN.fullmatch(name) or name == "index":
        raise MemoryError("invalid entry name")


def validate_line(value: str, field: str, maximum: int = 200) -> None:
    if not isinstance(value, str) or not 1 <= len(value) <= maximum or CONTROL_PATTERN.search(value):
        raise MemoryError(f"invalid {field}: expected 1..{maximum} characters without control characters")


def secret_guard(*values: str) -> None:
    for name, pattern in SECRET_RULES:
        if any(pattern.search(value) for value in values):
            raise MemoryError(name)


def validate_entry(entry: dict) -> None:
    validate_name(entry.get("name"))
    if entry.get("type") not in ENTRY_TYPES:
        raise MemoryError("invalid entry type")
    updated = entry.get("updated")
    if not isinstance(updated, str) or not re.fullmatch(r"\d{4}-\d{2}-\d{2}", updated):
        raise MemoryError("invalid updated date")
    try:
        date.fromisoformat(updated)
    except ValueError:
        raise MemoryError("invalid updated date") from None
    validate_line(entry.get("description"), "description")
    body = entry.get("body")
    if not isinstance(body, str) or not body.strip() or len(body.encode("utf-8")) > MAX_BODY_BYTES:
        raise MemoryError(f"invalid body: expected non-blank text up to {MAX_BODY_BYTES} UTF-8 bytes")
    secret_guard(entry["description"], body)


def serialize_entry(entry: dict) -> bytes:
    validate_entry(entry)
    front = "---\n" + "".join(f"{key}: {entry[key]}\n" for key in ("name", "type", "updated"))
    # A JSON-quoted scalar is also valid YAML; always quote to avoid YAML ambiguities.
    front += "description: " + json.dumps(entry["description"], ensure_ascii=False) + "\n---\n\n"
    return (front + entry["body"].rstrip("\n") + "\n").encode("utf-8")


def parse_entry(raw: bytes) -> dict:
    try:
        text = raw.decode("utf-8")
        if not text.startswith("---\n"):
            raise ValueError
        front, body = text[4:].split("\n---\n", 1)
        fields = {}
        for line in front.splitlines():
            key, value = line.split(":", 1)
            if key not in ("name", "type", "updated", "description") or key in fields:
                raise ValueError
            value = value.strip()
            if value.startswith('"'):
                value = json.loads(value)
            elif value.startswith("'"):
                if not value.endswith("'"):
                    raise ValueError
                value = value[1:-1].replace("''", "'")
            fields[key] = value
        fields["body"] = body.removeprefix("\n").rstrip("\n")
    except (ValueError, UnicodeError, TypeError):
        raise MemoryError("invalid memory frontmatter") from None
    validate_entry(fields)
    return fields


def project_counts(root: Path) -> dict[str, int]:
    parent = safe_path(root, "projects")
    if not parent.exists():
        return {}
    result = {}
    for path in sorted(parent.iterdir()):
        safe_path(root, f"projects/{path.name}")
        if not PROJECT_PATTERN.fullmatch(path.name) or not path.is_dir():
            raise MemoryError("invalid project directory")
        result[path.name] = len(scope_entries(root, f"projects/{path.name}"))
    return result


def scope_directory(root: Path, scope: str, project: str | None = None, cwd: str | Path | None = None) -> tuple[str, str | None]:
    if scope == "global":
        if project is not None:
            raise MemoryError("global scope does not accept project")
        return "global", None
    if scope != "project":
        raise MemoryError("invalid scope")
    if project is not None and not isinstance(project, str):
        raise MemoryError("invalid project key")
    if project is None or project.startswith(("/", "~")):
        project = resolve_project(project or cwd)
        if project is None:
            keys = ", ".join(project_counts(root)) or "none"
            raise MemoryError(f"not in a git repository; specify project; existing projects: {keys}")
    if not isinstance(project, str) or not PROJECT_PATTERN.fullmatch(project):
        raise MemoryError("invalid project key")
    relative = f"projects/{project}"
    safe_path(root, relative)
    return relative, project


def scope_entries(root: Path, relative: str) -> list[dict]:
    directory = safe_path(root, relative)
    if not directory.exists():
        return []
    result = []
    for path in sorted(directory.iterdir()):
        safe_path(root, f"{relative}/{path.name}")
        if path.name == "INDEX.md" or path.suffix != ".md" or path.name.startswith("."):
            continue
        validate_name(path.stem)
        entry = parse_entry(read_bytes(root, f"{relative}/{path.name}"))
        if entry["name"] != path.stem:
            raise MemoryError("entry name differs from filename")
        result.append(entry)
        if len(result) > MAX_ENTRIES:
            raise MemoryError("scope exceeds 2000 entries")
    result.sort(key=lambda e: e["name"])
    result.sort(key=lambda e: e["updated"], reverse=True)
    return result


def rebuild_index(root: Path, relative: str) -> int:
    entries = scope_entries(root, relative)
    content = INDEX_MARKER
    included = 0
    for entry in entries[:200]:
        line = f"- [{entry['name']}]({entry['name']}.md) ({entry['type']}, {entry['updated']}): {entry['description']}\n"
        # Reserve room for the omission line, including multi-byte descriptions.
        if len((content + line).encode("utf-8")) > 24900:
            break
        content += line
        included += 1
    if included < len(entries):
        content += f"- ... {len(entries) - included} entries omitted; use memory_list to paginate.\n"
    atomic_write(root, f"{relative}/INDEX.md", content.encode("utf-8"))
    return len(entries)


def metadata(entry: dict, scope: str, project: str | None) -> dict:
    return dict(scope=scope, **({"project": project} if project else {}),
                **{key: entry[key] for key in ("name", "type", "updated", "description")})


def list_entries(scope: str, project: str | None = None, query: str = "", offset: int = 0,
                 limit: int = 20, cwd: str | Path | None = None) -> dict:
    if type(limit) is not int or not 1 <= limit <= 50 or type(offset) is not int or offset < 0:
        raise MemoryError("offset must be non-negative and limit must be 1..50")
    if not isinstance(query, str):
        raise MemoryError("query must be text")
    root = memory_root()
    relative, project = scope_directory(root, scope, project, cwd)
    entries = [e for e in scope_entries(root, relative)
               if query.casefold() in " ".join(e[k] for k in ("name", "type", "description")).casefold()]
    result = {"entries": [], "total": len(entries), "offset": offset, "next_offset": None}
    if scope == "project":
        result["available_projects"] = project_counts(root)
        # Bound even the project summary on installations with many repositories.
        while len(json.dumps(result, ensure_ascii=False).encode("utf-8")) > 4000:
            result["available_projects"].popitem()
            result["projects_truncated"] = True
    for entry in entries[offset:offset + limit]:
        result["entries"].append(metadata(entry, scope, project))
        result["next_offset"] = offset + len(result["entries"]) if offset + len(result["entries"]) < len(entries) else None
        if len(json.dumps(result, ensure_ascii=False).encode("utf-8")) > 8192:
            result["entries"].pop()
            result["next_offset"] = offset + len(result["entries"])
            break
    return result


def read_entry(scope: str, name: str, project: str | None = None, cwd: str | Path | None = None) -> dict:
    validate_name(name)
    root = memory_root()
    relative, project = scope_directory(root, scope, project, cwd)
    try:
        raw = read_bytes(root, f"{relative}/{name}.md")
    except FileNotFoundError:
        raise MemoryError("memory entry does not exist") from None
    entry = parse_entry(raw)
    if entry["name"] != name:
        raise MemoryError("entry name differs from filename")
    return dict(metadata(entry, scope, project), body=entry["body"], revision=hashlib.sha256(raw).hexdigest())


def verify_revision(root: Path, relative: str, expected_revision: str, allow_create: bool = False) -> None:
    path = safe_path(root, relative)
    if expected_revision == "null" and allow_create:
        if path.exists():
            raise MemoryError("entry already exists; creation requires a missing entry")
        return
    if not isinstance(expected_revision, str) or not REVISION_PATTERN.fullmatch(expected_revision):
        raise MemoryError("expected_revision must be a full SHA-256 revision" + (" or null for creation" if allow_create else ""))
    if not path.exists():
        raise MemoryError("entry missing; cannot update or archive")
    if hashlib.sha256(read_bytes(root, relative)).hexdigest() != expected_revision:
        raise MemoryError("revision mismatch; read the entry again before updating")


def write_entry(scope: str, name: str, entry_type: str, description: str, body: str,
                expected_revision: str, project: str | None = None, cwd: str | Path | None = None) -> dict:
    entry = dict(name=name, type=entry_type, updated=today(), description=description, body=body)
    raw = serialize_entry(entry)
    root = memory_root()
    relative, project = scope_directory(root, scope, project, cwd)
    with locked(root):
        target = f"{relative}/{name}.md"
        verify_revision(root, target, expected_revision, allow_create=True)
        existing = scope_entries(root, relative)
        if expected_revision == "null" and len(existing) >= MAX_ENTRIES:
            raise MemoryError("scope exceeds 2000 entries")
        atomic_write(root, target, raw)
        rebuild_index(root, relative)
    return dict(metadata(entry, scope, project), body=entry["body"].rstrip("\n"), revision=hashlib.sha256(raw).hexdigest())


def archive_entry(scope: str, name: str, expected_revision: str, reason: str, replacement: str = "",
                  project: str | None = None, cwd: str | Path | None = None) -> dict:
    validate_name(name)
    validate_line(reason, "reason")
    if replacement:
        validate_line(replacement, "replacement")
    secret_guard(reason, replacement)
    root = memory_root()
    relative, project = scope_directory(root, scope, project, cwd)
    with locked(root):
        target = f"{relative}/{name}.md"
        verify_revision(root, target, expected_revision)
        entries = scope_entries(root, relative)  # Validate the entire scope before modifying it.
        entry = next(e for e in entries if e["name"] == name)
        label = f"project/{project}" if project else "global"
        detail = reason + (f"; replaced by {replacement}" if replacement else "")
        line = f"- {entry['updated']} ~~[{label}/{name}] {entry['description']}~~ · archived {today()} ({detail})\n"
        archive = safe_path(root, "archive.md")
        content = read_bytes(root, "archive.md").decode("utf-8") if archive.exists() else "# Archive\n\n"
        if not re.search(r"(?m)^# Archive$", content):
            raise MemoryError("archive.md must contain # Archive")
        content = re.sub(r"(?m)^# Archive\n?", lambda _m: "# Archive\n" + line, content, count=1)
        atomic_write(root, "archive.md", content.encode("utf-8"))
        safe_path(root, target).unlink()
        count = rebuild_index(root, relative)
        if project and count == 0:
            directory = safe_path(root, relative)
            if set(p.name for p in directory.iterdir()) == {"INDEX.md"}:
                safe_path(root, f"{relative}/INDEX.md").unlink()
                directory.rmdir()
    return {"archived": name, "scope": scope, "project": project}


def reindex(scope: str | None = None, project: str | None = None) -> dict:
    root = memory_root()
    result = {}
    with locked(root):
        if scope == "global" or scope is None and project is None:
            if scope == "global" and project is not None:
                raise MemoryError("global scope does not accept project")
            result["global"] = rebuild_index(root, "global")
        if scope in (None, "project"):
            projects = [scope_directory(root, "project", project)[1]] if project else list(project_counts(root))
            for key in projects:
                result[f"projects/{key}"] = rebuild_index(root, f"projects/{key}")
        elif scope != "global":
            raise MemoryError("invalid scope")
    return result


def status() -> dict:
    root = memory_root()
    result = {"root": str(root), "global_entries": len(scope_entries(root, "global")),
              "available_projects": project_counts(root), "is_child": os.environ.get("REXIAN_CHILD") == "1"}
    for relative in ("worklog-index.md", "archive.md", ".dream_state.json", ".pull_state.json"):
        result[relative] = safe_path(root, relative).is_file()
    journal = safe_path(root, "journal")
    result["journal_months"] = sorted(p.stem for p in journal.glob("*.md") if safe_path(root, f"journal/{p.name}").is_file())
    return result


def record_child_session(session_id: str) -> None:
    validate_line(session_id, "session ID", 200)
    root = memory_root()
    with locked(root):
        path = safe_path(root, ".child_sessions")
        existing = read_bytes(root, ".child_sessions").decode("utf-8").splitlines() if path.exists() else []
        if session_id not in existing:
            existing.append(session_id)
        atomic_write(root, ".child_sessions", ("\n".join(existing[-500:]) + "\n").encode("utf-8"))


def startup_index(root: Path, relative: str) -> str:
    entries = scope_entries(root, relative)
    if not entries:
        return ""
    path = safe_path(root, f"{relative}/INDEX.md")
    if not path.exists():
        with locked(root):
            rebuild_index(root, relative)
    return read_bytes(root, f"{relative}/INDEX.md").decode("utf-8").strip()


def build_startup_injection(cwd: str | Path, is_child: bool) -> str:
    root = memory_root()
    project = resolve_project(cwd)
    if is_child:
        if project is None:
            return ""
        index = startup_index(root, f"projects/{project}")
        if not index:
            return ""
        return f"{STARTUP_MARKER}\nRead-only project memory for {project}. Use memory_read for full entries on demand.\n\n{index}"
    global_index = startup_index(root, "global")
    counts = project_counts(root)
    project_index = startup_index(root, f"projects/{project}") if project else ""
    if not global_index and not project_index and not counts:
        return ""
    parts = [STARTUP_MARKER]
    if global_index:
        parts.append("Global memory\n" + global_index)
    parts.append("Use memory_list and memory_read on demand; memory_write and memory_archive require exact revisions. "
                 "Reference ~/.agent/memory/worklog-index.md, archive.md, and journal/ on demand, not automatically.")
    if project:
        parts.append(f"Project memory for {project}\n{project_index}" if project_index else f"No project memories exist yet for {project}.")
    else:
        parts.append("Available projects: " + (", ".join(f"{key} ({count})" for key, count in counts.items()) or "none") + ".")
    return "\n\n".join(parts)
