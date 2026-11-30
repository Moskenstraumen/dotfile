-- Run a fast zero-LLM command or file slice read in a detached Rex terminal block
-- (mode="detached_exec") with automatic block cleanup.

if os.getenv("REX_PANE_CHILD") == "1" then
  error("nested rex-pane execution is forbidden inside a rex-pane block", 0)
end

local args = rex.args or {}
if args.mode and args.mode ~= "detached_exec" then
  error("unsupported mode: " .. tostring(args.mode), 0)
end

local host = args.host or "mac"
local timeout_sec = tonumber(args.timeout_sec) or 65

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
