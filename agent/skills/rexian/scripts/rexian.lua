-- Rex snapshot API 37 driver. Interactive workers always occupy normal windows.
-- rex.exec.session(argv, opts) requires `rex do -s SESSION`; session.attach alone
-- does not set its execution context. The Python CLI resolves and supplies -s.
if os.getenv("REXIAN_CHILD") == "1" then
  error("nested rexian execution is forbidden inside a rexian worker", 0)
end

local args = rex.args or {}
local sid = assert(rex.session_id, "run rexian.lua with rex do -s SESSION")
local host = args.host or "local"
local TERMINAL = "com.superlogical.terminal"

local function call(method, params)
  params = params or {}
  params.session_id = sid
  local result, err = rex.call(method, params)
  if err ~= nil then error(method .. ": " .. tostring(err), 0) end
  return result
end

local function terminal(method, bid, params)
  params = params or {}
  params.session_id = sid
  params.block_id = bid
  local result, err = rex.block.call(TERMINAL, method, params)
  if err ~= nil then error(method .. ": " .. tostring(err), 0) end
  return result
end

local function close_window(wid)
  return call("session.close_window", {window_id = wid})
end

local function read_screen(bid)
  local result = terminal("format", bid, {
    format = "text", trim = false, unwrap = true, max_bytes = 131072,
  })
  if result.content then return result.content end
  if not result.id then return "" end
  local chunks, offset = {}, 0
  while true do
    local part = terminal("blob_read", bid, {
      id = result.id, offset = offset, max_bytes = 131072,
    })
    local data = part.data or ""
    chunks[#chunks + 1] = data
    offset = offset + #data
    if part.eof or #data == 0 then break end
  end
  return table.concat(chunks)
end

local function exec_session(cwd, driver, request, timeout_sec, max_bytes)
  -- Driver output is a nonce-delimited, base64-encoded JSON envelope. Nothing
  -- from login startup, ANSI rendering, or the command itself is parsed as JSON.
  local result, err = rex.exec.session({
    "zsh", "-lc",
    'export PATH="$HOME/.local/bin:$HOME/.nvm/current/bin:/opt/homebrew/bin:$PATH" REXIAN_CHILD=1; cd -- "$1" && exec python3 -c "$2" "$3"',
    "rexian-probe", cwd, driver, request,
  }, {cwd = cwd, timeout = timeout_sec, max_bytes = max_bytes or 16777216})
  if result == nil then error("rex.exec.session: " .. tostring(err), 0) end
  return {
    ok = result.ok == true, state = result.timed_out and "timeout" or "done",
    host = host, rex_session_id = sid, raw = result.output or "",
    exit_code = result.code, timed_out = result.timed_out == true,
    truncated = result.truncated == true,
  }
end

local mode = args.mode or "exec_session"
if mode == "exec_session" then
  return exec_session(assert(args.cwd), assert(args.py_driver),
    assert(args.req_b64), args.timeout_sec or 65, args.max_bytes)
end

if mode == "close_window" then
  local wid = assert(args.window_id, "window_id is required")
  close_window(wid)
  return {ok = true, state = "closed", host = host, rex_session_id = sid, window_id = wid}
end

if mode == "start" then
  local label = args.label or "rexian"
  local result = call("session.new_window", {
    window_label = label, focus = false, idempotency_key = assert(args.idempotency_key),
    layout = rex.layout.block{
      flavor = TERMINAL .. ".shell", label = label,
      options = {
        cwd = assert(args.cwd), size = {columns = 200, rows = 60},
        command = assert(args.command), exit = {on_completion = false},
      },
    },
  })
  return {
    ok = true, state = "started", host = host, rex_session_id = sid,
    window_id = assert(result.window_id), block_id = assert(result.block_ids[1]),
  }
end

if mode ~= "wait" then error("unsupported mode: " .. tostring(mode), 0) end

local bid = assert(args.block_id, "block_id is required")
local wid = args.window_id or ""
local started = os.time()
local slice_sec = tonumber(args.slice_sec) or 180
local worker_started = tonumber(args.started_at) or started
local last_probe = 0

local function auth_needed(screen)
  return screen:find("Paste authorization code", 1, true) ~= nil
    or screen:find("Enter authorization code", 1, true) ~= nil
    or screen:find("GEMINI_API_KEY is not set", 1, true) ~= nil
    or screen:find("No API key found", 1, true) ~= nil
    or screen:find("Not authenticated", 1, true) ~= nil
    or (screen:find("accounts.google.com/o/oauth2", 1, true) ~= nil
      and screen:find("code", 1, true) ~= nil)
end

local function check()
  local view = call("session.view")
  local found_window = false
  for _, window in ipairs(view.windows or {}) do
    if window.window_id == wid then found_window = true end
  end
  local block = nil
  for _, candidate in ipairs(call("session.list_blocks").blocks or {}) do
    if candidate.block_id == bid then block = candidate; break end
  end
  if block and wid == "" then
    wid = block.window_id or ""
    found_window = wid ~= ""
  end
  if not block or not found_window or block.window_id ~= wid then
    return {
      ok = false, done = true, state = "window_closed", host = host,
      rex_session_id = sid, window_id = wid, block_id = bid, kept_open = false,
      message = "target Rex window or block is no longer present in its original window",
    }
  end

  local process = terminal("process", bid)
  local exited = process.last_exit ~= nil
  local status = terminal("program_status", bid)
  local root = nil
  for _, record in ipairs(status.records or {}) do
    if record.id == nil or record.id == "" then root = record; break end
  end
  local osc_state = root and root.state or nil
  local osc_kind = root and root.kind or nil
  local osc_updated_at = root and root.updated_at or nil
  local osc_error = osc_state == "error" or osc_state == "failed"
  local osc_blocked = (not exited) and osc_state == "blocked"
  local auth_status = osc_blocked and osc_kind == "auth"
  local screen = ""
  if exited or osc_error or osc_blocked or os.time() - worker_started >= 8 then
    screen = read_screen(bid)
  end
  local needs_auth = auth_status or auth_needed(screen)
  local probe = exec_session("/tmp", assert(args.py_driver),
    assert(args.inspect_req_b64), 25)
  if not probe.ok or probe.truncated then
    error("transcript probe failed: " .. probe.raw, 0)
  end
  local settled = probe.raw:find(assert(args.settled_marker), 1, true) ~= nil
  local bridge_blocked = (not exited) and args.blocked_marker ~= nil
    and args.blocked_marker ~= "" and probe.raw:find(args.blocked_marker, 1, true) ~= nil
  if bridge_blocked and screen == "" then screen = read_screen(bid) end
  local is_blocked = osc_blocked or bridge_blocked
  local snap = {
    host = host, rex_session_id = sid, window_id = wid, block_id = bid,
    probe_raw = probe.raw, exited = exited,
    exit_code = exited and process.last_exit.exit_code or nil,
    osc_state = osc_state, osc_msg = root and root.msg or nil,
    osc_kind = osc_kind, osc_updated_at = osc_updated_at, blocked = is_blocked,
    screen = screen, auth_needed = needs_auth,
  }
  if settled or exited or needs_auth or is_blocked or osc_error then
    snap.kept_open = args.keep_open == true or needs_auth or is_blocked
    if not snap.kept_open then
      close_window(wid)
      snap.closed = true
    end
    return snap
  end
  return nil
end

-- Check immediately after reconnect, then only bounded slices. Waiting never
-- restarts an agent: its window and transcript survive a client disconnect.
while true do
  local now = os.time()
  if last_probe == 0 or now - last_probe >= 4 then
    local snap = check()
    last_probe = os.time()
    if snap then return snap end
  end
  local remaining = slice_sec - (os.time() - started)
  if remaining <= 0 then
    return {ok = true, done = false, state = "working", host = host,
      rex_session_id = sid, window_id = wid, block_id = bid, kept_open = true}
  end
  local event = rex.wait("block_event", function(e, ctx)
    return ctx.block_id == bid and (e.name == "child_exited"
      or e.name == "program_status_changed")
  end, math.min(3, remaining))
  if event then last_probe = 0 end
end
