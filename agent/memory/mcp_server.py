#!/usr/bin/env python3
"""Dependency-free JSON-RPC 2.0 MCP server over newline-delimited stdio."""

from __future__ import annotations

import json
import os
import sys
from pathlib import Path

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
    from memory import core, sync
else:
    from . import core, sync

COMMON = {
    "scope": {"type": "string", "enum": ["global", "project"]},
    "project": {"type": "string", "description": "Repository key or absolute repository path; omitted resolves from cwd."},
    "cwd": {"type": "string", "description": "Current repository directory for project resolution."},
}
NAME = {"type": "string", "pattern": "^[a-z0-9][a-z0-9_-]{0,79}$", "description": "Entry slug, excluding index."}
REVISION = {"type": "string", "pattern": "^[0-9a-f]{64}$", "description": "Exact revision from memory_read."}


def tool(name: str, description: str, properties: dict, required: list[str], read_only: bool) -> dict:
    return {"name": name, "description": description,
            "inputSchema": {"type": "object", "properties": dict(COMMON, **properties),
                            "required": ["scope", *required], "additionalProperties": False},
            "annotations": {"readOnlyHint": read_only, "destructiveHint": not read_only,
                            "idempotentHint": read_only, "openWorldHint": not read_only}}


TOOLS = [
    tool("memory_list", "List metadata only, newest first; paginated, limit 1..50, result at most 8 KiB.",
         {"query": {"type": "string", "default": ""}, "offset": {"type": "integer", "minimum": 0, "default": 0},
          "limit": {"type": "integer", "minimum": 1, "maximum": 50, "default": 20}}, [], True),
    tool("memory_read", "Read an entry's metadata, full body, and SHA-256 revision for a subsequent update or archive.",
         {"name": NAME}, ["name"], True),
    tool("memory_write", "Create or update a validated entry and rebuild its index. Creation requires literal null; updates require the exact revision. Sync defaults to true.",
         {"name": NAME, "entry_type": {"type": "string", "enum": list(core.ENTRY_TYPES)},
          "description": {"type": "string", "minLength": 1, "maxLength": 200},
          "body": {"type": "string", "description": f"Non-blank text, at most {core.MAX_BODY_BYTES} UTF-8 bytes; no credentials."},
          "expected_revision": dict(REVISION, pattern="^(null|[0-9a-f]{64})$"),
          "sync": {"type": "boolean", "default": True}},
         ["name", "entry_type", "description", "body", "expected_revision"], False),
    tool("memory_archive", "Archive an entry with its exact revision, delete the active entry, and rebuild its index. Sync defaults to true.",
         {"name": NAME, "expected_revision": REVISION, "reason": {"type": "string", "minLength": 1, "maxLength": 200},
          "replacement": {"type": "string", "maxLength": 200, "default": ""}, "sync": {"type": "boolean", "default": True}},
         ["name", "expected_revision", "reason"], False),
]


def available_tools() -> list[dict]:
    return TOOLS[:2] if os.environ.get("REXIAN_CHILD") == "1" else TOOLS


def call_tool(name: str, arguments: dict) -> dict:
    if name in ("memory_write", "memory_archive") and os.environ.get("REXIAN_CHILD") == "1":
        raise core.MemoryError("memory_write and memory_archive forbidden inside REXIAN_CHILD=1")
    definition = next((item for item in TOOLS if item["name"] == name), None)
    if definition is None:
        raise core.MemoryError("unknown memory tool")
    schema = definition["inputSchema"]
    if not isinstance(arguments, dict) or set(arguments) - set(schema["properties"]) or set(schema["required"]) - set(arguments):
        raise core.MemoryError("invalid tool arguments")
    args = {key: value for key, value in arguments.items() if value is not None or key in schema["required"]}
    for key, value in args.items():
        kind = schema["properties"][key]["type"]
        if not {"string": isinstance(value, str), "integer": type(value) is int, "boolean": type(value) is bool}[kind]:
            raise core.MemoryError(f"invalid argument type: {key}")
    should_sync = args.pop("sync", True)
    if name == "memory_list":
        return core.list_entries(**args)
    if name == "memory_read":
        return core.read_entry(**args)
    prepared = sync.prepare_mutation_sync(should_sync)
    result = core.write_entry(**args) if name == "memory_write" else core.archive_entry(**args)
    result["sync"] = sync.commit_mutation_sync(prepared)
    return result


def error(request_id, code: int, message: str) -> dict:
    return {"jsonrpc": "2.0", "id": request_id, "error": {"code": code, "message": message}}


def handle(request: dict) -> dict | None:
    if not isinstance(request, dict) or request.get("jsonrpc") != "2.0" or not isinstance(request.get("method"), str):
        return error(request.get("id") if isinstance(request, dict) else None, -32600, "Invalid Request")
    method = request["method"]
    if "id" not in request or method == "notifications/initialized":
        return None
    request_id = request["id"]
    if request_id is not None and (isinstance(request_id, bool) or not isinstance(request_id, (str, int, float))):
        return error(None, -32600, "Invalid Request")
    params = request.get("params", {})
    if not isinstance(params, dict):
        return error(request_id, -32602, "Invalid params")
    if method == "initialize":
        result = {"protocolVersion": params.get("protocolVersion") or "2025-03-26", "capabilities": {"tools": {}},
                  "serverInfo": {"name": "agent-memory", "version": "2.0.0"}}
    elif method == "ping":
        result = {}
    elif method == "tools/list":
        result = {"tools": available_tools()}
    elif method == "tools/call":
        try:
            value = call_tool(params.get("name"), params.get("arguments", {}))
            result = {"content": [{"type": "text", "text": json.dumps(value, ensure_ascii=False)}], "isError": False}
        except core.MemoryError as exc:
            result = {"content": [{"type": "text", "text": str(exc)}], "isError": True}
        except Exception:
            print("agent-memory: tool operation failed", file=sys.stderr)
            result = {"content": [{"type": "text", "text": "memory operation failed"}], "isError": True}
    else:
        return error(request_id, -32601, "Method not found")
    return {"jsonrpc": "2.0", "id": request_id, "result": result}


def reject_json_constant(value: str) -> None:
    raise ValueError("invalid JSON constant")


def main() -> int:
    for line in sys.stdin:
        try:
            request = json.loads(line, parse_constant=reject_json_constant)
        except ValueError:
            response = error(None, -32700, "Parse error")
        else:
            try:
                response = handle(request)
            except Exception:
                print("agent-memory: request handling failed", file=sys.stderr)
                response = error(request.get("id") if isinstance(request, dict) else None, -32603, "Internal error")
        if response is not None:
            print(json.dumps(response, ensure_ascii=False, allow_nan=False), flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
