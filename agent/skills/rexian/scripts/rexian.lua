-- Rexian Lua driver for Rex servers:
--   mode = "detached_exec" : fast zero-LLM probe / read / exec in a detached block
--   mode = "start"         : start an interactive agent in a detached block and return IDs immediately
--   mode = "wait"          : wait one bounded slice on an active block/job (reconnect-safe, auto-promotes on auth/keep_open)
--   mode = "promote_block" : promote a detached block into an unfocused Rex window
--   mode = "close_window"  : close a Rex window (and optionally a block)
--   mode = "close_block"   : close a detached or placed Rex block

if os.getenv("REXIAN_CHILD") == "1" then
  error("nested rexian execution is forbidden inside a rexian worker", 0)
end

local args = rex.args or {}
local mode = args.mode or "detached_exec"
local host = args.host or "mac"

local TERMINAL = "com.superlogical.terminal"

local TRANSIENT_LABELS = {
  ["rexian-probe"] = true,
  ["rexian-det"] = true,
  ["rexian-exec"] = true,
  ["rexian-base"] = true,
  ["rex-exec"] = true,
  ["rex-read"] = true,
  ["rex-probe"] = true,
}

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

local function close_block(bid)
  if type(bid) ~= "string" or bid == "" then
    return nil
  end
  local _, err = rex.call("block.close", {
    session_id = rex_sid,
    block_id = bid,
  })
  return err
end

local function is_not_found_err(err)
  if err == nil then
    return false
  end
  local s = tostring(err):lower()
  return s:find("not_found", 1, true) ~= nil or s:find("not found", 1, true) ~= nil
end

local function close_worker(wid, bid)
  local werr = nil
  local has_wid = type(wid) == "string" and wid ~= ""
  if has_wid then
    werr = close_window(wid)
  end
  local berr = nil
  if type(bid) == "string" and bid ~= "" then
    berr = close_block(bid)
    if berr ~= nil and has_wid and is_not_found_err(berr) then
      berr = nil
    end
  end
  return werr or berr
end

local function block_age_sec(bid)
  if type(bid) ~= "string" then
    return nil
  end
  local h8, h4 = bid:match("^block:(%x%x%x%x%x%x%x%x)%-(%x%x%x%x)%-7")
  if not h8 or not h4 then
    return nil
  end
  local n8 = tonumber(h8, 16)
  local n4 = tonumber(h4, 16)
  if not n8 or not n4 then
    return nil
  end
  local ms = n8 * 65536 + n4
  return os.time() - (ms / 1000)
end

local function gc_dead_detached_blocks()
  local blks, lerr = rex.call("session.list_blocks", { session_id = rex_sid })
  if lerr ~= nil or type(blks) ~= "table" then
    return
  end
  for _, b in ipairs(blks.blocks or {}) do
    local is_terminal = (b.creator_name == nil or b.creator_name == TERMINAL)
    local is_unowned = (b.owner == nil or b.owner == "")
    if b.placement == "detached" and is_terminal and is_unowned then
      local ok_p, proc, perr = pcall(term_call, "process", { block_id = b.block_id })
      if ok_p and perr == nil and type(proc) == "table" and proc.last_exit ~= nil then
        local label = b.label or ""
        if TRANSIENT_LABELS[label] then
          close_block(b.block_id)
        else
          local age = block_age_sec(b.block_id)
          if age == nil or age >= 15 then
            close_block(b.block_id)
          end
        end
      end
    end
  end
end

local function promote_block(bid, label)
  local blks, lerr = rex.call("session.list_blocks", { session_id = rex_sid })
  if lerr ~= nil then
    return nil, "session.list_blocks failed: " .. tostring(lerr)
  end
  local target = nil
  for _, b in ipairs((blks and blks.blocks) or {}) do
    if b.block_id == bid then
      target = b
      break
    end
  end
  if not target then
    return nil, "block not found: " .. tostring(bid)
  end
  if type(target.window_id) == "string" and target.window_id ~= "" then
    return target.window_id, nil
  end

  local win_label = label
  if type(win_label) ~= "string" or win_label == "" then
    if type(target.label) == "string" and target.label ~= "" then
      win_label = target.label
    else
      win_label = "rexian"
    end
  end

  local win, werr = rex.call("session.new_window", {
    session_id = rex_sid,
    window_label = win_label,
    focus = false,
    layout = rex.layout.block{
      flavor = "com.superlogical.terminal.shell",
      label = win_label,
      options = {
        command = { "sh", "-c", "sleep 60" },
        exit = { on_completion = true },
      },
    },
  })
  if werr ~= nil or not win or not win.window_id then
    return nil, "new_window failed: " .. tostring(werr)
  end

  local carrier_wid = win.window_id
  local placeholder_bid = win.block_ids and win.block_ids[1]
  if type(placeholder_bid) ~= "string" or placeholder_bid == "" then
    close_window(carrier_wid)
    return nil, "carrier window missing placeholder block"
  end

  local _, merr = rex.call("session.move_block", {
    session_id = rex_sid,
    block_id = bid,
    anchor_block_id = placeholder_bid,
    direction = "horizontal",
    side = "before",
  })
  if merr ~= nil then
    close_window(carrier_wid)
    return nil, tostring(merr)
  end

  close_block(placeholder_bid)
  return carrier_wid, nil
end

local has_close_window = type(args.close_window) == "string" and args.close_window ~= ""
local has_close_block = type(args.close_block) == "string" and args.close_block ~= ""

if mode == "close_window" then
  if not has_close_window and not has_close_block then
    return { ok = false, state = "error", host = host, message = "close_window is required" }
  end
  local cerr = close_worker(args.close_window or "", args.close_block or "")
  if cerr ~= nil then
    return { ok = false, state = "error", host = host, message = tostring(cerr) }
  end
  return {
    ok = true,
    state = "closed",
    host = host,
    window_id = args.close_window or "",
    block_id = args.close_block or "",
  }
end

if mode == "close_block" then
  if not has_close_block then
    return { ok = false, state = "error", host = host, message = "close_block is required" }
  end
  local cerr = close_worker(args.close_window or "", args.close_block)
  if cerr ~= nil then
    return { ok = false, state = "error", host = host, message = tostring(cerr) }
  end
  return {
    ok = true,
    state = "closed",
    host = host,
    window_id = args.close_window or "",
    block_id = args.close_block,
  }
end

if has_close_window or has_close_block then
  close_worker(args.close_window or "", args.close_block or "")
end

if mode == "promote_block" then
  local bid = args.block_id
  if type(bid) ~= "string" or bid == "" then
    return { ok = false, state = "error", host = host, message = "block_id is required" }
  end
  local wid, perr = promote_block(bid, args.label or "")
  if perr ~= nil or not wid then
    return { ok = false, state = "error", host = host, message = tostring(perr or "promote_block failed") }
  end
  return {
    ok = true,
    state = "promoted",
    host = host,
    rex_session_id = rex_sid,
    window_id = wid,
    block_id = bid,
  }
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
  pcall(gc_dead_detached_blocks)
  local cwd = assert(args.cwd, "cwd is required")
  local command = assert(args.command, "command is required")
  local label = args.label or "rexian"

  local blk, err = rex.call("session.new_block", {
    session_id = rex_sid,
    flavor = "com.superlogical.terminal.shell",
    label = label,
    options = {
      cwd = cwd,
      size = { columns = 200, rows = 60 },
      command = command,
      exit = { on_completion = false },
    },
  })
  if err ~= nil or not blk or not blk.block_id then
    error("new_block failed: " .. tostring(err), 0)
  end

  return {
    ok = true,
    state = "started",
    host = host,
    rex_session_id = rex_sid,
    window_id = "",
    block_id = blk.block_id,
  }
end

if mode == "wait" then
  local wid = args.window_id or ""
  local bid = assert(args.block_id, "block_id is required")
  local label = args.label or "rexian"
  local py_driver = assert(args.py_driver, "py_driver is required")
  local inspect_req_b64 = assert(args.inspect_req_b64, "inspect_req_b64 is required")
  local slice_sec = tonumber(args.slice_sec) or 180
  local keep_open = args.keep_open == true
  local started_at = tonumber(args.started_at) or os.time()

  local function find_block()
    local blks = rex.call("session.list_blocks", { session_id = rex_sid })
    for _, b in ipairs((blks and blks.blocks) or {}) do
      if b.block_id == bid then
        return b
      end
    end
    return nil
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
    if done and not keep then
      close_worker(wid, bid)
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
    local blk = find_block()
    if not blk then
      local pr = probe(inspect_req_b64)
      return finish_wait(true, false, "window_closed", {
        probe_raw = pr and pr.raw or "",
        message = "target Rex block was closed before completion",
      }, false)
    end
    wid = (type(blk.window_id) == "string" and blk.window_id ~= "") and blk.window_id or ""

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

  local function maybe_return_terminal(snap)
    if snap.done == true then
      return snap
    end
    snap.rex_session_id = rex_sid
    snap.window_id = wid
    snap.block_id = bid
    snap.probe_check = true
    local settled_hit = snap.probe_raw and snap.probe_raw:find("REXIAN_SETTLED_TRUE", 1, true) ~= nil
    local osc_err = (snap.osc_state == "error" or snap.osc_state == "failed")
    if not (settled_hit or snap.exited or snap.auth_needed or osc_err) then
      return nil
    end
    if snap.auth_needed or keep_open then
      if wid == "" then
        local pwid = promote_block(bid, label)
        if pwid then
          wid = pwid
          snap.window_id = wid
        end
      end
    else
      close_worker(wid, bid)
      snap.closed = true
    end
    return snap
  end

  local slice_started = os.time()
  local last_probe_ts = 0

  -- Immediate check on entry (harvests tasks completed while Mac slept).
  local initial = check_once(true)
  if initial then
    last_probe_ts = os.time()
    -- Return immediately to Python if exited, auth_needed, settled, or osc_state terminal;
    -- Python decodes probe_raw and decides whether settled is true.
    local done_initial = maybe_return_terminal(initial)
    if done_initial then
      return done_initial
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
        local done_snap = maybe_return_terminal(snap)
        if done_snap then
          return done_snap
        end
      end
    end
  end
end

error("unsupported mode: " .. tostring(mode), 0)
