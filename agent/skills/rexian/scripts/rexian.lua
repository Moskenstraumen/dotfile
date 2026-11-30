-- Rexian Lua driver for Rex servers:
--   mode = "detached_exec" : fast zero-LLM probe / read / exec in a detached block
--   mode = "start"         : open an unfocused interactive agent window and return IDs immediately
--   mode = "wait"          : wait one bounded slice on an active window/job (reconnect-safe)
--   mode = "close_window"  : close a kept-open Rex window

if os.getenv("REXIAN_CHILD") == "1" then
  error("nested rexian execution is forbidden inside a rexian worker", 0)
end

local args = rex.args or {}
local mode = args.mode or "detached_exec"
local host = args.host or "mac"

local TERMINAL = "com.superlogical.terminal"

local function resolve_and_attach_session(explicit)
  local sid = nil
  local ls, lerr = rex.call("session.list", {})
  if lerr ~= nil then
    error("session.list failed: " .. tostring(lerr), 0)
  end
  local sessions = (ls and ls.sessions) or {}
  if type(explicit) == "string" and explicit ~= "" then
    for _, s in ipairs(sessions) do
      if s.session_id == explicit or s.label == explicit then
        sid = s.session_id
        break
      end
    end
    if not sid then
      sid = explicit
    end
  elseif #sessions > 0 then
    sid = sessions[1].session_id
  else
    local created, cerr = rex.call("session.create", { label = "work" })
    if cerr ~= nil or not created or not created.session_id then
      error("session.create failed: " .. tostring(cerr), 0)
    end
    sid = created.session_id
  end

  local _, aerr = rex.call("session.attach", { session_id = sid })
  if aerr ~= nil then
    error("session.attach failed: " .. tostring(aerr), 0)
  end
  return sid
end

local rex_sid = resolve_and_attach_session(args.rex_session)

local function term_call(method, params)
  params = params or {}
  params.session_id = rex_sid
  return rex.block.call(TERMINAL, method, params)
end

local function close_window(wid)
  if type(wid) ~= "string" or wid == "" then
    return nil
  end
  local _, err = rex.call("session.close_window", {
    session_id = rex_sid,
    window_id = wid,
  })
  return err
end

if type(args.close_window) == "string" and args.close_window ~= "" then
  local cerr = close_window(args.close_window)
  if mode == "close_window" then
    if cerr ~= nil then
      return { ok = false, state = "error", host = host, message = tostring(cerr) }
    end
    return { ok = true, state = "closed", host = host, window_id = args.close_window }
  end
end

if mode == "close_window" then
  return { ok = false, state = "error", host = host, message = "close_window is required" }
end

local function read_full_terminal_text(bid, max_bytes)
  local res, err = term_call("format", {
    block_id = bid,
    format = "text",
    trim = false,
    unwrap = true,
    max_bytes = max_bytes or 983040,
  })
  if not res then
    return "", err
  end
  if type(res.content) == "string" and res.content ~= "" then
    return res.content, nil
  end
  if res.id then
    local chunks = {}
    local offset = 0
    while true do
      local part, berr = term_call("blob_read", {
        block_id = bid,
        id = res.id,
        offset = offset,
        max_bytes = 262144,
      })
      if not part then
        return table.concat(chunks), berr
      end
      local data = part.data or ""
      table.insert(chunks, data)
      offset = offset + #data
      if part.eof or #data == 0 then
        break
      end
    end
    return table.concat(chunks), nil
  end
  return "", nil
end

local function run_detached_python(cwd, label, py_driver, req_b64, timeout_sec)
  local blk, err = rex.call("session.new_block", {
    session_id = rex_sid,
    flavor = "com.superlogical.terminal.shell",
    label = label or "rexian-det",
    options = {
      cwd = cwd or "/tmp",
      size = { columns = 256, rows = 64 },
      exit = { on_completion = false },
      command = {
        "zsh",
        "-lc",
        'export PATH="$HOME/.local/bin:$HOME/.nvm/current/bin:/opt/homebrew/bin:$PATH" REXIAN_CHILD=1 GIT_PAGER=cat PAGER=cat; cd -- "$1" 2>/dev/null || cd "$HOME"; exec python3 -c "$2" "$3"',
        "rexian-det",
        cwd or "/tmp",
        py_driver,
        req_b64,
      },
    },
  })
  if err ~= nil or not blk or not blk.block_id then
    error("new_block failed: " .. tostring(err), 0)
  end

  local bid = blk.block_id
  local ok_run, result = pcall(function()
    local started = os.time()
    local exit_code = nil
    local limit = tonumber(timeout_sec) or 65

    while true do
      local proc = term_call("process", { block_id = bid })
      if proc and proc.last_exit ~= nil then
        exit_code = proc.last_exit.exit_code or 0
        break
      end

      local elapsed = os.time() - started
      if elapsed >= limit then
        local raw = read_full_terminal_text(bid, 262144)
        return {
          ok = false,
          state = "timeout",
          host = host,
          message = string.format("detached command timed out after %ds", limit),
          raw = raw,
        }
      end

      local slice = math.min(2, math.max(0.2, limit - elapsed))
      local ev = rex.wait("block_event", function(e, c)
        return c.block_id == bid and e.name == "child_exited"
      end, slice)
      if ev and ev.exit_code ~= nil then
        exit_code = ev.exit_code
        break
      end
    end

    local raw, fmt_err = read_full_terminal_text(bid, 983040)
    return {
      ok = true,
      state = "done",
      host = host,
      exit_code = exit_code or 0,
      raw = raw,
      format_error = fmt_err,
    }
  end)

  local _, close_err = rex.call("block.close", {
    session_id = rex_sid,
    block_id = bid,
  })
  if not ok_run then
    error(result, 0)
  end
  if close_err ~= nil then
    result.close_error = tostring(close_err)
  end
  return result
end

if mode == "detached_exec" then
  local cwd = assert(args.cwd, "cwd is required")
  local py_driver = assert(args.py_driver, "py_driver is required")
  local req_b64 = assert(args.req_b64, "req_b64 is required")
  local label = args.label or "rexian-det"
  return run_detached_python(cwd, label, py_driver, req_b64, args.timeout_sec or 65)
end

if mode == "start" then
  local cwd = assert(args.cwd, "cwd is required")
  local command = assert(args.command, "command is required")
  local label = args.label or "rexian"

  local win, err = rex.call("session.new_window", {
    session_id = rex_sid,
    window_label = label,
    focus = false,
    layout = rex.layout.block{
      flavor = "com.superlogical.terminal.shell",
      label = label,
      options = {
        cwd = cwd,
        size = { columns = 200, rows = 60 },
        command = command,
        exit = { on_completion = false },
      },
    },
  })
  if err ~= nil or not win or not win.window_id then
    error("new_window failed: " .. tostring(err), 0)
  end

  return {
    ok = true,
    state = "started",
    host = host,
    rex_session_id = rex_sid,
    window_id = win.window_id,
    block_id = win.block_ids and win.block_ids[1] or "",
  }
end

if mode == "wait" then
  local wid = args.window_id or ""
  local bid = assert(args.block_id, "block_id is required")
  local py_driver = assert(args.py_driver, "py_driver is required")
  local inspect_req_b64 = assert(args.inspect_req_b64, "inspect_req_b64 is required")
  local slice_sec = tonumber(args.slice_sec) or 180
  local keep_open = args.keep_open == true
  local started_at = tonumber(args.started_at) or os.time()

  local function block_exists()
    local blks = rex.call("session.list_blocks", { session_id = rex_sid })
    for _, b in ipairs((blks and blks.blocks) or {}) do
      if b.block_id == bid then
        return true
      end
    end
    return false
  end

  local function find_root_record(ps)
    local records = ps and ps.records
    if type(records) ~= "table" then
      return nil
    end
    if type(records[""]) == "table" then
      return records[""]
    end
    for _, rec in ipairs(records) do
      if type(rec) == "table" and (rec.id == nil or rec.id == "") then
        return rec
      end
    end
    return nil
  end

  local function screen_needs_auth(scr)
    if type(scr) ~= "string" or scr == "" then
      return false
    end
    return scr:find("Paste authorization code", 1, true) ~= nil
      or scr:find("Enter authorization code", 1, true) ~= nil
      or scr:find("GEMINI_API_KEY is not set", 1, true) ~= nil
      or (scr:find("accounts.google.com/o/oauth2", 1, true) ~= nil and scr:find("code", 1, true) ~= nil)
  end

  local function probe(req_b64)
    return run_detached_python("/tmp", "rexian-probe", py_driver, req_b64, 25)
  end

  local function finish_wait(done, ok, state, extra, force_keep)
    local keep = keep_open or (not ok)
    if force_keep ~= nil then
      keep = force_keep
    end
    if done and not keep and wid ~= "" then
      close_window(wid)
    end
    local out = {
      done = done,
      ok = ok,
      state = state,
      host = host,
      rex_session_id = rex_sid,
      window_id = wid,
      block_id = bid,
      kept_open = keep,
    }
    if extra then
      for k, v in pairs(extra) do
        out[k] = v
      end
    end
    return out
  end

  local function check_once(force_probe)
    if not block_exists() then
      local pr = probe(inspect_req_b64)
      return finish_wait(true, false, "window_closed", {
        probe_raw = pr and pr.raw or "",
        message = "target Rex block was closed before completion",
      }, false)
    end

    local proc = term_call("process", { block_id = bid })
    local exited = (proc and proc.last_exit ~= nil)
    local exit_code = exited and (proc.last_exit.exit_code or 0) or nil

    local ps = term_call("program_status", { block_id = bid })
    local root_rec = find_root_record(ps)
    local osc_state = root_rec and root_rec.state or nil

    if force_probe or exited or osc_state == "done" or osc_state == "idle" or osc_state == "error" or osc_state == "failed" then
      local pr = probe(inspect_req_b64)
      local scr = nil
      if exited or osc_state == "error" or osc_state == "failed" or (os.time() - started_at >= 8) then
        scr = read_full_terminal_text(bid, 131072)
      end
      return {
        probe_raw = pr and pr.raw or "",
        exited = exited,
        exit_code = exit_code,
        osc_state = osc_state,
        osc_msg = root_rec and root_rec.msg or nil,
        screen = scr,
        auth_needed = screen_needs_auth(scr),
      }
    end
    return nil
  end

  local slice_started = os.time()
  local last_probe_ts = 0

  -- Immediate check on entry (harvests tasks completed while Mac slept).
  local initial = check_once(true)
  if initial then
    initial.rex_session_id = rex_sid
    initial.window_id = wid
    initial.block_id = bid
    initial.probe_check = true
    last_probe_ts = os.time()
    -- Return immediately to Python if exited, auth_needed, or osc_state terminal;
    -- Python decodes probe_raw and decides whether settled is true.
    if initial.exited or initial.auth_needed or (initial.probe_raw and initial.probe_raw:find("REXIAN_SETTLED_TRUE", 1, true) ~= nil) then
      if not keep_open and initial.probe_raw and initial.probe_raw:find("REXIAN_SETTLED_TRUE", 1, true) ~= nil and wid ~= "" then
        close_window(wid)
        initial.closed = true
      end
      return initial
    end
  end

  while true do
    local now = os.time()
    local elapsed = now - slice_started
    if elapsed >= slice_sec then
      return finish_wait(false, true, "working", nil, true)
    end

    local wait_dur = math.min(3, math.max(1, slice_sec - elapsed))
    local ev = rex.wait("block_event", function(e, c)
      if c.block_id ~= bid then
        return false
      end
      if e.name == "program_status_changed" then
        return e.id == nil or e.id == ""
      end
      return e.name == "child_exited"
    end, wait_dur)

    local now2 = os.time()
    local should_probe = (ev ~= nil) or (now2 - last_probe_ts >= 4)
    if should_probe then
      last_probe_ts = now2
      local snap = check_once(true)
      if snap then
        if snap.done == true then
          return snap
        end
        snap.rex_session_id = rex_sid
        snap.window_id = wid
        snap.block_id = bid
        snap.probe_check = true
        local settled_hit = snap.probe_raw and snap.probe_raw:find("REXIAN_SETTLED_TRUE", 1, true) ~= nil
        if settled_hit or snap.exited or snap.auth_needed or snap.osc_state == "error" or snap.osc_state == "failed" then
          if settled_hit and not keep_open and wid ~= "" then
            close_window(wid)
            snap.closed = true
          end
          return snap
        end
      end
    end
  end
end

error("unsupported mode: " .. tostring(mode), 0)
