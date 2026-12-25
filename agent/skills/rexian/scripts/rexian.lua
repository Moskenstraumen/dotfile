-- Native Rex API driver. No public CLI flags are interpreted here.
if os.getenv("REXIAN_CHILD") == "1" then
  error("nested rexian execution is forbidden inside a rexian worker", 0)
end

local args = rex.args or {}
local sid = rex.session_id
local host = args.host or "local"
local TERMINAL = "com.superlogical.terminal"

local function call(method, params)
  local result, err = rex.call(method, params or {})
  if err ~= nil then error(method .. ": " .. tostring(err), 0) end
  return result
end

local attached = {}
local function session_call(method, params)
  params = params or {}
  params.session_id = assert(sid, "session context is required")
  if not attached[sid] then
    call("session.attach", {session_id = sid})
    attached[sid] = true
  end
  return call(method, params)
end

local function destroy_empty_session()
  -- close_window already attached this connection. A concurrent worker may
  -- destroy the session between any of these calls; only that error is harmless.
  local function cleanup_call(method)
    local result, err = rex.call(method, {session_id = sid})
    if err ~= nil then
      if tostring(err):find("code=session_not_found)", 1, true) then return nil end
      error(method .. ": " .. tostring(err), 0)
    end
    return result
  end
  local view = cleanup_call("session.view")
  if view == nil then return end
  local listing = cleanup_call("session.list_blocks")
  if listing == nil then return end
  if #(view.windows or {}) == 0 and #(listing.blocks or {}) == 0 then
    cleanup_call("session.destroy")
  end
end

local function terminal(method, bid, params)
  params = params or {}
  params.session_id, params.block_id = assert(sid), bid
  local result, err = rex.block.call(TERMINAL, method, params)
  if err ~= nil then error(method .. ": " .. tostring(err), 0) end
  return result
end

local function read_screen(bid)
  local result = terminal("format", bid, {
    format = "text", trim = false, unwrap = true, max_bytes = 131072,
    area = {from = {tag = "active", x = 0, y = 0}},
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

local function auth_needed(screen)
  return screen:find("Paste authorization code", 1, true) ~= nil
    or screen:find("Enter authorization code", 1, true) ~= nil
    or screen:find("GEMINI_API_KEY is not set", 1, true) ~= nil
    or screen:find("No API key found", 1, true) ~= nil
    or screen:find("Not authenticated", 1, true) ~= nil
    or (screen:find("accounts.google.com/o/oauth2", 1, true) ~= nil
      and screen:find("code", 1, true) ~= nil)
end

local function blocked_prompt(screen)
  return screen:find("Select an option", 1, true) ~= nil
    or screen:find("Choose an option", 1, true) ~= nil
    or screen:find("Do you want to proceed?", 1, true) ~= nil
    or screen:find("Press Enter to continue", 1, true) ~= nil
end

local function harness_name(value)
  value = (value or ""):lower()
  if value == "antigravity" or value == "agy" then return "agy" end
  if value == "pi" then return "pi" end
  local name = value:match("([^/]+)$") or value
  if name == "agy" or name:find("antigravity", 1, true) then return "agy" end
  if name == "pi" or value:find("pi-coding-agent/", 1, true) then return "pi" end
end

local function snapshot(block, view)
  local process = terminal("process", block.block_id)
  local status = terminal("program_status", block.block_id)
  local pwd = terminal("pwd", block.block_id)
  local root = {}
  for _, record in ipairs(status.records or {}) do
    if record.id == nil or record.id == "" then root = record; break end
  end
  local harness = harness_name(root.app)
  for _, proc in ipairs({process.foreground or {}, process.child or {}}) do
    harness = harness or harness_name(proc.script) or harness_name(proc.invoked_path)
      or harness_name(proc.argv0) or harness_name(proc.name)
  end
  local fg = process.foreground or process.child or {}
  local window_label = ""
  for _, window in ipairs(view.windows or {}) do
    if window.window_id == block.window_id then window_label = window.label or "" end
  end
  return {
    host = host, rex_session_id = sid, rex_session_label = view.label or "",
    window_id = block.window_id or "", window_label = window_label,
    block_id = block.block_id, block_label = block.label or "",
    harness = harness, pid = fg.pid, cwd = fg.cwd or pwd.pwd,
    osc_state = root.state, osc_kind = root.kind, title = root.title,
    msg = root.msg, updated_at = root.updated_at, exited = process.last_exit ~= nil,
    exit_code = process.last_exit and process.last_exit.exit_code or nil,
  }
end

local function sessions(selector)
  local listing = call("session.list").sessions or {}
  if selector == nil or selector == "" then return listing end
  local resolved = call("target.resolve", {kinds = {"session"}, queries = {selector}}).results[1]
  if resolved.status ~= "resolved" then
    error("Rex session " .. selector .. ": " .. resolved.status .. "; candidates: " .. rex.json.encode(listing), 0)
  end
  local wanted = resolved.target.session_id
  for _, session in ipairs(listing) do
    if session.session_id == wanted then return {session} end
  end
  error("Rex session no longer present: " .. selector, 0)
end

local mode = assert(args.mode, "mode is required")
if mode == "ls" then
  local items = {}
  for _, session in ipairs(sessions(args.selector)) do
    sid = session.session_id
    local view = session_call("session.view")
    for _, block in ipairs(session_call("session.list_blocks").blocks or {}) do
      if block.creator_name == TERMINAL or (block.flavor or ""):find(TERMINAL, 1, true) then
        local item = snapshot(block, view)
        if args.all or (item.harness and not item.exited) then items[#items + 1] = item end
      elseif args.all then
        local window_label = ""
        for _, window in ipairs(view.windows or {}) do
          if window.window_id == block.window_id then window_label = window.label or "" end
        end
        items[#items + 1] = {host = host, rex_session_id = sid, rex_session_label = view.label,
          window_id = block.window_id or "", window_label = window_label,
          block_id = block.block_id, block_label = block.label}
      end
    end
  end
  return {ok = true, host = host, items = items}
end

if mode == "resolve" then
  local scope = args.selector and args.selector ~= "" and {session = args.selector} or nil
  -- No caller context: omitted --session intentionally searches every session.
  local resolved = call("target.resolve", {
    kinds = {"window", "block"}, queries = {assert(args.target)}, scope = scope,
  }).results[1]
  local candidates = {}
  if resolved.status == "resolved" then candidates = {resolved.target}
  elseif resolved.status == "ambiguous" then candidates = resolved.candidates or {} end
  -- A window and its identically labeled sole block are one adoptable target.
  local blocks, seen = {}, {}
  for _, candidate in ipairs(candidates) do
    if candidate.kind == "window" or candidate.kind == "block" then
      sid = candidate.session_id
      for _, block in ipairs(session_call("session.list_blocks").blocks or {}) do
        if (candidate.kind == "block" and block.block_id == candidate.block_id)
          or (candidate.kind == "window" and block.window_id == candidate.window_id) then
          if not seen[block.block_id] then
            seen[block.block_id] = true
            blocks[#blocks + 1] = {session_id = sid, block = block}
          end
        end
      end
    end
  end
  if #blocks ~= 1 then
    local available = {}
    for _, session in ipairs(sessions(args.selector)) do
      sid = session.session_id
      available[#available + 1] = {session_id = sid, label = session.label,
        blocks = session_call("session.list_blocks").blocks}
    end
    error("adopt target " .. args.target .. ": " .. (#blocks > 1 and "ambiguous" or "not_found")
      .. "; candidates: " .. rex.json.encode(available), 0)
  end
  sid = blocks[1].session_id
  local block = blocks[1].block
  if not block.window_id then error("adopt requires a live window, not a detached block", 0) end
  return snapshot(block, session_call("session.view"))
end

assert(sid, "run rexian.lua with rex do -s SESSION")
local function exec_session(cwd, driver, request, timeout_sec, max_bytes)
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

if mode == "exec_session" then
  return exec_session(assert(args.cwd), assert(args.py_driver),
    assert(args.req_b64), args.timeout_sec or 65, args.max_bytes)
end
if mode == "start" then
  local label = args.label or "rexian"
  local result = session_call("session.new_window", {
    window_label = label, focus = false, idempotency_key = assert(args.idempotency_key),
    layout = rex.layout.block{
      flavor = TERMINAL .. ".shell", label = label,
      options = {cwd = assert(args.cwd), size = {columns = 200, rows = 60},
        command = assert(args.command), exit = {on_completion = false}},
    },
  })
  return {ok = true, state = "started", host = host, rex_session_id = sid,
    window_id = assert(result.window_id), block_id = assert(result.block_ids[1])}
end

local bid, wid = assert(args.block_id), args.window_id or ""
local function find_block()
  local view = session_call("session.view")
  for _, block in ipairs(session_call("session.list_blocks").blocks or {}) do
    if block.block_id == bid and block.window_id == wid then
      for _, window in ipairs(view.windows or {}) do
        if window.window_id == wid then return block, view end
      end
    end
  end
end

if mode == "presence" then
  local view = session_call("session.view")
  local focused = false
  for _, window in ipairs(view.windows or {}) do
    if view.active_window_id == wid and window.window_id == wid
      and window.focused_block_id == bid then focused = true end
  end
  local app_attached = false
  for _, client in ipairs(call("client.list").clients or {}) do
    if (client.info or {}).kind == "app" and client.connection_state == "connected" then
      for _, session_id in ipairs(client.session_ids or {}) do
        if session_id == sid then app_attached = true end
      end
    end
  end
  return {rex_focused = focused and app_attached}
end

if mode == "submit" or mode == "preflight" then
  local block, view = find_block()
  if not block then error("adopt pre-send rejected: target window is missing", 0) end
  local before = snapshot(block, view)
  local screen = read_screen(bid)
  before.screen = screen:sub(-4096)
  local state = before.osc_state
  if before.exited or state == "working" or state == "blocked" or auth_needed(screen)
    or (state == nil and blocked_prompt(screen))
    or (state ~= nil and state ~= "idle" and state ~= "done") then
    error("adopt pre-send rejected: osc_state=" .. tostring(state) .. " exited=" .. tostring(before.exited)
      .. "\nscreen tail:\n" .. screen:sub(-4096), 0)
  end
  if mode == "submit" then
    -- One native write; never retry this side effect after a transport failure.
    terminal("input", bid, {parts = {{paste = assert(args.prompt)}, {key = "enter"}}})
  end
  return before
end

-- Persistent watching returns on changes, not settlement. Python owns the
-- durable turn state and callbacks; each reconnect starts from that baseline.
if mode == "watch" then
  local started = os.time()
  local slice_sec = tonumber(args.slice_sec) or 180
  local baseline = args.baseline_status or {}
  local function changed_snapshot()
    local ok, block, view = pcall(find_block)
    if not ok then
      if tostring(block):find("code=session_not_found)", 1, true) then block = nil
      else error(block, 0) end
    end
    if not block then
      return {state = "window_closed", kept_open = true, window_open = false}
    end
    local item = snapshot(block, view)
    item.screen = read_screen(bid):sub(-4096)
    item.auth_needed = (item.osc_state == "blocked" and item.osc_kind == "auth") or auth_needed(item.screen)
    item.state = item.exited and "exited" or item.auth_needed and "auth_needed" or item.osc_state or "idle"
    item.kept_open, item.window_open = true, true
    -- Streaming output and working-status refreshes stay inside this RPC.
    -- Screen-only detection is reserved for a pending prompt on a settled pane.
    local status_changed = item.state ~= "working" and item.updated_at ~= baseline.updated_at
    local screen_changed = args.watch_screen == true and baseline.state ~= "working"
      and item.screen ~= baseline.screen
    if args.snapshot_only or item.exited or item.state ~= baseline.state
      or item.auth_needed ~= baseline.auth_needed or status_changed or screen_changed then return item end
  end
  while true do
    local item = changed_snapshot()
    if item then return item end
    local remaining = slice_sec - (os.time() - started)
    if remaining <= 0 then return {unchanged = true} end
    -- Also check every two seconds for window removal and screen-only prompts.
    rex.wait("block_event", function(e, ctx)
      return ctx.block_id == bid and (e.name == "child_exited" or e.name == "program_status_changed")
    end, math.min(2, remaining))
  end
end
if mode ~= "wait" then error("unsupported mode: " .. mode, 0) end

local started, worker_started = os.time(), tonumber(args.started_at) or os.time()
local slice_sec, last_probe = tonumber(args.slice_sec) or 180, 0
local turn_seen = args.turn_seen == true or not args.single_turn
local baseline = args.baseline_status or {}

local function check()
  local block, view = find_block()
  if not block then
    return {ok = false, done = true, state = "window_closed", host = host,
      rex_session_id = sid, window_id = wid, block_id = bid, kept_open = false,
      message = "target Rex window or block is no longer present in its original window"}
  end
  local item = snapshot(block, view)
  local state = item.osc_state
  local screen = read_screen(bid)
  if state == "working" or (item.updated_at and item.updated_at ~= baseline.updated_at)
    or (args.single_turn and os.time() - worker_started >= 3 and screen:sub(-4096) ~= (baseline.screen or "")) then
    turn_seen = true
  end
  local needs_auth = (state == "blocked" and item.osc_kind == "auth") or auth_needed(screen)
  local raw, settled, bridge_blocked = "", false, false
  if not args.program_only then
    local probe = exec_session("/tmp", assert(args.py_driver), assert(args.inspect_req_b64), 25)
    if not probe.ok or probe.truncated then error("transcript probe failed: " .. probe.raw, 0) end
    raw = probe.raw
    settled = raw:find(assert(args.settled_marker), 1, true) ~= nil and state ~= "working"
    bridge_blocked = raw:find(assert(args.blocked_marker), 1, true) ~= nil
  else
    settled = turn_seen and (state == "done" or state == "idle")
  end
  local blocked = state == "blocked" or bridge_blocked
  if blocked and not needs_auth and os.time() < (args.suppress_blocked_until or 0) and not bridge_blocked
    and (item.osc_kind == nil or item.osc_kind == "question") then
    -- Wait for the answered prompt's stale status to clear. Suppressing only
    -- blocked could close the window on a concurrent settlement or process exit.
    return
  end
  if settled or item.exited or needs_auth or blocked or state == "error" or state == "failed" then
    local keep = args.keep_open == true or needs_auth or blocked
    local snap = {host = host, rex_session_id = sid, window_id = wid, block_id = bid,
      probe_raw = raw, settled = settled, exited = item.exited, exit_code = item.exit_code,
      osc_state = state, osc_msg = item.msg, osc_kind = item.osc_kind,
      osc_updated_at = item.updated_at, screen = screen, auth_needed = needs_auth,
      kept_open = keep, turn_seen = turn_seen}
    if not keep then
      session_call("session.close_window", {window_id = wid})
      snap.closed = true
      destroy_empty_session()
    end
    return snap
  end
end

while true do
  local now = os.time()
  if last_probe == 0 or now - last_probe >= 2 then
    local snap = check()
    last_probe = os.time()
    if snap then return snap end
  end
  local remaining = slice_sec - (os.time() - started)
  if remaining <= 0 then
    return {ok = true, done = false, state = "working", host = host,
      rex_session_id = sid, window_id = wid, block_id = bid, kept_open = true, turn_seen = turn_seen}
  end
  local event = rex.wait("block_event", function(e, ctx)
    return ctx.block_id == bid and (e.name == "child_exited" or e.name == "program_status_changed")
  end, math.min(2, remaining))
  if event then last_probe = 0 end
end
