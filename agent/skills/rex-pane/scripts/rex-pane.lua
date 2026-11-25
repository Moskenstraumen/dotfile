-- Execute an interactive Pi task in a Rex tab (mode="pi", waiting on OSC 7501
-- program_status events), answer/continue an open ask_user_question pane in place
-- (mode="answer"), close a window (mode="close_window"), or run a fast zero-LLM
-- command / file slice in a detached Rex terminal block (mode="detached_exec").

if os.getenv("REX_PANE_CHILD") == "1" then
  error("nested rex-pane execution is forbidden inside a delegated pane", 0)
end

local args = rex.args or {}
local mode = args.mode or "pi"
local host = args.host or "mac"
local timeout_sec = tonumber(args.timeout_sec) or 3600

local TERMINAL = "com.superlogical.terminal"

local function resolve_and_attach_session()
  local explicit = args.rex_session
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

local rex_sid = resolve_and_attach_session()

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

if mode == "detached_exec" then
  local cwd = assert(args.cwd, "cwd is required")
  local py_driver = assert(args.py_driver, "py_driver is required")
  local req_b64 = assert(args.req_b64, "req_b64 is required")
  local label = args.label or "rex-det"

  local blk, err = rex.call("session.new_block", {
    session_id = rex_sid,
    flavor = "com.superlogical.terminal.shell",
    label = label,
    options = {
      cwd = cwd,
      size = { columns = 256, rows = 64 },
      exit = { on_completion = false },
      command = {
        "zsh",
        "-lc",
        'export PATH="$HOME/.local/bin:$HOME/.nvm/current/bin:/opt/homebrew/bin:$PATH" REX_PANE_CHILD=1 GIT_PAGER=cat PAGER=cat; cd -- "$1" 2>/dev/null || cd "$HOME"; exec python3 -c "$2" "$3"',
        "rex-pane-det",
        cwd,
        py_driver,
        req_b64,
      },
    },
  })
  if err ~= nil or not blk or not blk.block_id then
    error("new_block failed: " .. tostring(err), 0)
  end

  local bid = blk.block_id
  local function close_detached_block()
    local _, close_err = rex.call("block.close", {
      session_id = rex_sid,
      block_id = bid,
    })
    return close_err
  end

  local ok_run, result = pcall(function()
    local started = os.time()
    local exit_code = nil

    while true do
      local proc = term_call("process", { block_id = bid })
      if proc and proc.last_exit ~= nil then
        exit_code = proc.last_exit.exit_code or 0
        break
      end

      local elapsed = os.time() - started
      if elapsed >= timeout_sec then
        local raw = read_full_terminal_text(bid, 262144)
        return {
          ok = false,
          state = "timeout",
          host = host,
          message = string.format("detached command timed out after %ds", timeout_sec),
          raw = raw,
        }
      end

      local slice = math.min(2, math.max(0.2, timeout_sec - elapsed))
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

  local close_err = close_detached_block()
  if not ok_run then
    error(result, 0)
  end
  if close_err ~= nil then
    result.close_error = tostring(close_err)
  end
  return result
end

local pi_session_id = assert(args.pi_session_id, "pi_session_id is required")
local session_file = args.session_file or ""
local label = args.label or ("pi:" .. pi_session_id:sub(1, 8))
local extractor = assert(args.extractor, "extractor path is required")
local baseline_lines = tonumber(args.baseline_lines) or 0
local keep_open = args.keep_open == true

local function capture_block_screen(bid)
  local res = term_call("format", {
    block_id = bid,
    format = "text",
    trim = true,
    unwrap = true,
    max_bytes = 65536,
  })
  return (res and res.content) or ""
end

local function screen_looks_like_questionnaire(scr)
  if type(scr) ~= "string" or scr == "" then
    return false
  end
  if scr:find("running ask_user_question", 1, true) ~= nil then
    return true
  end
  if scr:find("Esc to cancel", 1, true) == nil then
    return false
  end
  return scr:find("Enter to select", 1, true) ~= nil
    or scr:find("to expand", 1, true) ~= nil
    or scr:find("to collapse", 1, true) ~= nil
    or scr:find("Review your answers", 1, true) ~= nil
    or scr:find("Type something.", 1, true) ~= nil
end

local function screen_looks_collapsed(scr)
  if type(scr) ~= "string" then
    return false
  end
  return scr:find("to expand", 1, true) ~= nil
    and scr:find("Enter to select", 1, true) == nil
    and scr:find("Type something.", 1, true) == nil
end

local function get_window_first_block(win)
  if type(win.focused_block_id) == "string" and win.focused_block_id ~= "" then
    return win.focused_block_id
  end
  for _, layer in ipairs(win.layers or {}) do
    for _, blk in ipairs(layer.blocks or {}) do
      if type(blk.block_id) == "string" and blk.block_id ~= "" then
        return blk.block_id
      end
    end
  end
  return nil
end

local function find_open_ask_windows()
  local view = rex.call("session.view", { session_id = rex_sid })
  local matches = {}
  local short_label = "pi:" .. pi_session_id:sub(1, 8)
  for _, w in ipairs((view and view.windows) or {}) do
    local w_bid = get_window_first_block(w)
    if w_bid then
      local label_match = (w.label == label) or (w.label == short_label)
      if label_match and screen_looks_like_questionnaire(capture_block_screen(w_bid)) then
        table.insert(matches, { window_id = w.window_id, block_id = w_bid, label = w.label })
      end
    end
  end
  return matches
end

local function resolve_existing_window(req_wid, req_bid)
  local view, verr = rex.call("session.view", { session_id = rex_sid })
  if verr ~= nil or not view then
    return nil, nil, "session.view failed: " .. tostring(verr)
  end
  if type(req_wid) == "string" and req_wid ~= "" then
    for _, w in ipairs(view.windows or {}) do
      if w.window_id == req_wid then
        local bid = (type(req_bid) == "string" and req_bid ~= "") and req_bid or get_window_first_block(w)
        if not bid then
          return nil, nil, "window has no terminal block: " .. req_wid
        end
        return w.window_id, bid, nil
      end
    end
    return nil, nil, "window not found: " .. req_wid
  end
  if type(req_bid) == "string" and req_bid ~= "" then
    for _, w in ipairs(view.windows or {}) do
      for _, layer in ipairs(w.layers or {}) do
        for _, blk in ipairs(layer.blocks or {}) do
          if blk.block_id == req_bid then
            return w.window_id, req_bid, nil
          end
        end
      end
    end
    return nil, nil, "block not found: " .. req_bid
  end

  local matches = find_open_ask_windows()
  if #matches == 1 then
    return matches[1].window_id, matches[1].block_id, nil
  elseif #matches > 1 then
    return nil, nil, string.format("multiple open ask_user_question windows match %s; pass --window-id", label)
  end
  return nil, nil, string.format("no open ask_user_question window found for %s; pass --window-id", label)
end

local wid, bid

if mode == "answer" then
  local rerr
  wid, bid, rerr = resolve_existing_window(args.window_id, args.block_id)
  if not wid or not bid then
    return {
      ok = false,
      state = "error",
      host = host,
      label = label,
      rex_session_id = rex_sid,
      pi_session_id = pi_session_id,
      kept_open = false,
      message = rerr,
    }
  end
else
  local cwd = assert(args.cwd, "cwd is required")
  local prompt = assert(args.prompt, "prompt is required")
  local set_pi_name = args.set_pi_name ~= false

  if args.prior_has_open_ask == true then
    local open_asks = find_open_ask_windows()
    if #open_asks > 0 then
      local w = open_asks[1]
      return {
        ok = false,
        state = "blocked",
        host = host,
        label = label,
        rex_session_id = rex_sid,
        window_id = w.window_id,
        block_id = w.block_id,
        pi_session_id = pi_session_id,
        kept_open = true,
        message = string.format(
          "session still has an open ask_user_question in %s; reply in place with --answer / --cancel (or pass --close-window %s first)",
          w.window_id,
          w.window_id
        ),
        screen = capture_block_screen(w.block_id),
      }
    end
  end

  local cmd = {
    "zsh",
    "-lc",
    'export PATH="$HOME/.local/bin:$HOME/.nvm/current/bin:/opt/homebrew/bin:$PATH" PI_PROGRAM_STATUS=1 REX_PANE_CHILD=1; command -v pi >/dev/null 2>&1 || for d in "$HOME"/.nvm/versions/node/*/bin; do [ -x "$d/pi" ] && PATH="$d:$PATH"; done; cd -- "$1" && shift && exec pi "$@"',
    "rex-pane",
    cwd,
  }
  if session_file ~= "" then
    table.insert(cmd, "--session")
    table.insert(cmd, session_file)
  else
    table.insert(cmd, "--session-id")
    table.insert(cmd, pi_session_id)
  end
  if set_pi_name and label ~= "" then
    table.insert(cmd, "--name")
    table.insert(cmd, label)
  end
  if args.model and args.model ~= "" then
    table.insert(cmd, "--model")
    table.insert(cmd, args.model)
  end
  if args.thinking and args.thinking ~= "" then
    table.insert(cmd, "--thinking")
    table.insert(cmd, args.thinking)
  end
  table.insert(cmd, "--")
  table.insert(cmd, prompt)

  local win, err = rex.call("session.new_window", {
    session_id = rex_sid,
    window_label = label,
    focus = false,
    layout = rex.layout.block{
      flavor = "com.superlogical.terminal.shell",
      label = label,
      options = {
        command = cmd,
        exit = { on_completion = false },
      },
    },
  })
  if err ~= nil or not win or not win.window_id then
    error("new_window failed: " .. tostring(err), 0)
  end
  wid = win.window_id
  bid = win.block_ids[1]
end

local function capture_screen()
  return capture_block_screen(bid)
end

local function term_write(data)
  local _, err = term_call("write", { block_id = bid, data = data })
  if err ~= nil then
    error("terminal write failed: " .. tostring(err), 0)
  end
end

local function term_paste(text)
  local _, err = rex.call("block.event", {
    session_id = rex_sid,
    block_id = bid,
    event = {
      type = "paste",
      payload = { text = text },
    },
  })
  if err ~= nil then
    error("block.event paste failed: " .. tostring(err), 0)
  end
end

local function inspect_session()
  local argv = {
    "python3",
    extractor,
    "--extract-session",
    "--host",
    host,
    "--session-id",
    pi_session_id,
    "--baseline-lines",
    tostring(baseline_lines),
  }
  if session_file ~= "" then
    table.insert(argv, "--baseline-file")
    table.insert(argv, session_file)
  end
  local r, exec_err = rex.exec(argv, { timeout = 25 })
  if not r or not r.ok or r.stdout == "" then
    return nil, (exec_err or (r and r.stderr) or "session extract failed")
  end
  local ok_dec, data = pcall(rex.json.decode, r.stdout)
  if not ok_dec then
    return nil, "invalid JSON from session extractor"
  end
  return data, nil
end

local function finish(ok, state, extra, keep_override)
  local keep
  if keep_override ~= nil then
    keep = keep_override
  else
    keep = keep_open or (not ok)
  end
  if not keep then
    close_window(wid)
  end
  local out = {
    ok = ok,
    state = state,
    host = host,
    label = label,
    rex_session_id = rex_sid,
    window_id = wid,
    block_id = bid,
    pi_session_id = pi_session_id,
    kept_open = keep,
  }
  if extra then
    for k, v in pairs(extra) do
      out[k] = v
    end
  end
  return out
end

local function submit_answer_plan(plan, target_tcid)
  local scr = capture_screen()
  if screen_looks_collapsed(scr) then
    term_write("\x1d")
    rex.sleep(0.18)
    scr = capture_screen()
  end
  if not screen_looks_like_questionnaire(scr) then
    return finish(false, "answer_failed", {
      message = "target pane is not showing an active ask_user_question dialog",
      screen = scr,
    }, true)
  end

  if plan.cancel == true then
    term_write("\x1b")
  else
    local answers = plan.answers or {}
    local is_multi_q = #answers > 1
    for idx, a in ipairs(answers) do
      local opts = a.options or {}
      local text = a.text or ""
      local note = a.note or ""
      local type_row = (tonumber(a.option_count) or 0) + 1

      if note ~= "" then
        term_write("n")
        rex.sleep(0.12)
        term_paste(note)
        rex.sleep(0.10)
        term_write("\r")
        rex.sleep(0.15)
      end

      if a.multi_select == true then
        for _, k in ipairs(opts) do
          term_write(tostring(k))
          rex.sleep(0.08)
        end
        if text ~= "" then
          term_write(tostring(type_row))
          rex.sleep(0.12)
          term_paste(text)
          rex.sleep(0.12)
          term_write("\r")
        else
          term_write(tostring(type_row))
          rex.sleep(0.10)
          term_write("\x1b[B")
          rex.sleep(0.10)
          term_write("\r")
        end
      else
        if #opts == 1 then
          term_write(tostring(opts[1]))
        else
          term_write(tostring(type_row))
          rex.sleep(0.12)
          term_paste(text)
          rex.sleep(0.12)
          term_write("\r")
        end
      end

      if is_multi_q then
        rex.sleep(0.18)
      end
    end

    if is_multi_q then
      local gnote = plan.global_note or ""
      if gnote ~= "" then
        term_write("n")
        rex.sleep(0.12)
        term_paste(gnote)
        rex.sleep(0.10)
        term_write("\r")
        rex.sleep(0.15)
      end
      term_write("\r")
    end
  end

  -- Verify in session JSONL that ask_user_question actually produced a toolResult.
  local cleared = false
  for _ = 1, 16 do
    rex.sleep(0.25)
    local info = inspect_session()
    if info then
      local b = info.blocked
      if type(b) ~= "table" or (target_tcid ~= "" and b.tool_call_id ~= target_tcid) then
        cleared = true
        break
      end
    end
  end
  if not cleared then
    return finish(false, "answer_failed", {
      message = "sent answer keystrokes but ask_user_question did not clear in session JSONL",
      tool_call_id = target_tcid,
      screen = capture_screen(),
    }, true)
  end
  return nil
end

if mode == "answer" then
  local plan = args.answer_plan
  if type(plan) == "table" then
    local err_res = submit_answer_plan(plan, args.target_tool_call_id or "")
    if err_res then
      return err_res
    end
  end
end

local started = os.time()
local last_checked_lines = baseline_lines
local last_poll_ts = started
local last_jsonl_poll_ts = started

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

local function finish_ask_user_blocked(b)
  return finish(false, "blocked", {
    message = b.message or "waiting on interactive input",
    kind = b.kind or "question",
    tool = b.tool or "ask_user_question",
    tool_call_id = b.tool_call_id or "",
    questions = b.questions,
    reply = (type(b.formatted) == "string" and b.formatted ~= "") and b.formatted or nil,
    screen = capture_screen(),
  }, true)
end

local function check_blocked_session(retry_delays)
  local info = inspect_session()
  if not (info and type(info.blocked) == "table") and type(retry_delays) == "table" then
    for _, delay in ipairs(retry_delays) do
      rex.sleep(delay)
      info = inspect_session()
      if info and type(info.blocked) == "table" then
        break
      end
    end
  end
  if info and info.total_lines then
    last_checked_lines = info.total_lines
  end
  if info and type(info.blocked) == "table" then
    return finish_ask_user_blocked(info.blocked)
  end
  return nil
end

local function check_child_exit()
  local proc = term_call("process", { block_id = bid })
  if proc and proc.last_exit ~= nil then
    local code = proc.last_exit.exit_code or 1
    local info = inspect_session()
    if code == 0 and info and info.settled then
      return finish(true, "done", {
        reply = info.reply or "",
        session_file = info.session_file,
        usage = info.usage,
      })
    end
    return finish(false, "exited", {
      exit_code = code,
      message = string.format("pane process exited early with status %d", code),
      reply = info and info.reply or nil,
      screen = capture_screen(),
    })
  end
  return nil
end

local function handle_root_record(rec)
  if not rec or not rec.state then
    return nil
  end
  if rec.state == "blocked" then
    local q_res = check_blocked_session(nil)
    if q_res then
      return q_res
    end
    return finish(false, "blocked", {
      message = rec.msg or "waiting on interactive input",
      kind = rec.kind,
      screen = capture_screen(),
    }, true)
  end
  if rec.state == "error" then
    local info = inspect_session()
    return finish(false, "error", {
      message = rec.msg or "pi reported an error",
      reply = info and info.reply or nil,
      screen = capture_screen(),
    })
  end
  if rec.state == "done" then
    local info, ext_err = inspect_session()
    if info and info.settled then
      return finish(true, "done", {
        reply = info.reply or "",
        session_file = info.session_file,
        usage = info.usage,
      })
    end
    if (ext_err or (info and not info.settled and #(info.active_bg or {}) == 0)) then
      rex.sleep(0.35)
      info = inspect_session()
      if info and info.settled then
        return finish(true, "done", {
          reply = info.reply or "",
          session_file = info.session_file,
          usage = info.usage,
        })
      end
    end
    if info and info.total_lines then
      last_checked_lines = info.total_lines
    end
  end
  return nil
end

local function run_periodic_checks(now)
  last_poll_ts = now

  local ps = term_call("program_status", { block_id = bid })
  local root_rec = find_root_record(ps)
  if root_rec then
    local res = handle_root_record(root_rec)
    if res then
      return res
    end
  end

  if screen_looks_like_questionnaire(capture_screen()) then
    local q_res = check_blocked_session({ 0.25 })
    if q_res then
      return q_res
    end
    last_jsonl_poll_ts = now
  elseif now - last_jsonl_poll_ts >= 15 then
    last_jsonl_poll_ts = now
    local q_res = check_blocked_session(nil)
    if q_res then
      return q_res
    end
  end

  local exit_res = check_child_exit()
  if exit_res then
    return exit_res
  end
  return nil
end

while true do
  local now = os.time()
  local elapsed = now - started
  if elapsed >= timeout_sec then
    return finish(false, "timeout", {
      message = string.format("timed out after %ds", timeout_sec),
      last_lines = last_checked_lines,
      screen = capture_screen(),
    })
  end

  local wait_slice = math.min(3, math.max(1, timeout_sec - elapsed))
  local ev = rex.wait("block_event", function(e, c)
    if c.block_id ~= bid then
      return false
    end
    if e.name == "program_status_changed" then
      return e.id == nil or e.id == ""
    end
    return e.name == "bell" or e.name == "child_exited"
  end, wait_slice)

  if ev then
    if ev.name == "program_status_changed" and ev.record then
      local res = handle_root_record(ev.record)
      if res then
        return res
      end
    elseif ev.name == "bell" then
      local res = check_blocked_session({ 0.25, 0.6 })
      if res then
        return res
      end
    elseif ev.name == "child_exited" then
      local res = check_child_exit()
      if res then
        return res
      end
    end
    local after_ev = os.time()
    if after_ev - last_poll_ts >= 3 then
      local res = run_periodic_checks(after_ev)
      if res then
        return res
      end
    end
  else
    local res = run_periodic_checks(os.time())
    if res then
      return res
    end
  end
end
