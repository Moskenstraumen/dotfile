-- Rex declarative actions for inspecting and managing detached background workers.
-- No keybindings are registered; invoke actions from the Command Palette or `rex do`.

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

local RETURN_TARGETS = {}

local function local_host_label()
  local home = os.getenv("HOME") or ""
  if home:sub(1, 7) == "/Users/" then
    return "mac"
  end
  return "local"
end

local function is_local_server_name(name)
  return name == nil or name == "" or name == local_host_label() or name == "local"
end

local function return_target_key(client_id, block_id)
  local cid = (type(client_id) == "string" and client_id ~= "") and client_id or "default"
  return cid .. "\t" .. tostring(block_id)
end

-- Resolve a server helper table for `name`.
-- When `ctx_server` is non-empty (action invoked while Rex.app is viewing a remote host),
-- bare `rex` routes to `ctx_server` rather than the home server, and `rex.server` only
-- resolves remote hosts listed in the action's `servers` list (never the home server).
local function resolve_server_by_name(name, ctx_server)
  local active_remote = (type(ctx_server) == "string" and ctx_server ~= "") and ctx_server or nil
  if is_local_server_name(name) then
    if active_remote ~= nil then
      return nil, true
    end
    return rex, true
  end
  if type(rex.server) == "function" then
    local ok, srv = pcall(rex.server, name)
    if ok and srv ~= nil then
      return srv, false
    end
  end
  if active_remote == name then
    return rex, false
  end
  return nil, false
end

local function find_block_window(srv, sid, bid)
  if srv == nil or type(sid) ~= "string" or sid == "" or type(bid) ~= "string" or bid == "" then
    return nil
  end
  pcall(srv.call, "session.attach", { session_id = sid })
  local ok, blks, err = pcall(srv.call, "session.list_blocks", { session_id = sid })
  if not ok or err ~= nil or type(blks) ~= "table" then
    return nil
  end
  for _, b in ipairs(blks.blocks or {}) do
    if b.block_id == bid then
      if type(b.window_id) == "string" and b.window_id ~= "" then
        return b.window_id
      end
      return nil
    end
  end
  return nil
end

local function clean_pwd(raw_pwd)
  if type(raw_pwd) ~= "string" or raw_pwd == "" then
    return ""
  end
  local path = raw_pwd:gsub("^file://[^/]*", "")
  path = path:gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end)
  return path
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

local function block_status(srv, sid, bid, proc)
  local ok, ps, err = pcall(srv.block.call, TERMINAL, "program_status", {
    session_id = sid,
    block_id = bid,
  })
  if ok and err == nil and type(ps) == "table" then
    local rec = find_root_record(ps)
    local state = rec and rec.state
    if type(state) == "string" and state ~= "" then
      return state
    end
  end
  if type(proc) ~= "table" then
    local pok, p, perr = pcall(srv.block.call, TERMINAL, "process", {
      session_id = sid,
      block_id = bid,
    })
    if pok and perr == nil and type(p) == "table" then
      proc = p
    end
  end
  if type(proc) == "table" and proc.last_exit ~= nil then
    local code = type(proc.last_exit) == "table" and proc.last_exit.exit_code or 0
    return "exited(" .. tostring(code or 0) .. ")"
  end
  return "detached"
end

local function block_pwd(srv, sid, bid)
  local ok, res, err = pcall(srv.block.call, TERMINAL, "pwd", {
    session_id = sid,
    block_id = bid,
  })
  if not ok or err ~= nil or type(res) ~= "table" then
    return ""
  end
  return clean_pwd(res.pwd)
end

local function collect_detached_items(ctx)
  local active_remote = (ctx and type(ctx.server) == "string" and ctx.server ~= "") and ctx.server or nil
  local targets = {}
  local seen_hosts = {}
  if active_remote == nil then
    local local_label = local_host_label()
    targets[#targets + 1] = { label = local_label, srv = rex, is_local = true }
    seen_hosts[local_label] = true
  end
  if type(rex.servers) == "function" and type(rex.server) == "function" then
    local ok_list, names = pcall(rex.servers)
    if ok_list and type(names) == "table" then
      for _, host in ipairs(names) do
        if not seen_hosts[host] then
          local ok_srv, remote_srv = pcall(rex.server, host)
          if ok_srv and remote_srv ~= nil then
            targets[#targets + 1] = {
              label = host,
              srv = remote_srv,
              is_local = false,
            }
            seen_hosts[host] = true
          end
        end
      end
    end
  end
  if active_remote ~= nil and not seen_hosts[active_remote] then
    targets[#targets + 1] = {
      label = active_remote,
      srv = rex,
      is_local = false,
    }
  end

  local items = {}
  local entries = {}

  for _, target in ipairs(targets) do
    pcall(function()
      local ls, lerr = target.srv.call("session.list", {})
      if lerr ~= nil or type(ls) ~= "table" then
        return
      end
      for _, s in ipairs(ls.sessions or {}) do
        local sid = s.session_id
        if type(sid) == "string" and sid ~= "" then
          pcall(target.srv.call, "session.attach", { session_id = sid })
          local blks, berr = target.srv.call("session.list_blocks", { session_id = sid })
          if berr == nil and type(blks) == "table" then
            local session_name = (type(s.label) == "string" and s.label ~= "") and s.label or sid
            for _, b in ipairs(blks.blocks or {}) do
              local label = b.label or ""
              local is_terminal = (b.creator_name == nil or b.creator_name == TERMINAL)
              if b.placement == "detached" and is_terminal then
                local bid = b.block_id
                local pok, proc, perr = pcall(target.srv.block.call, TERMINAL, "process", {
                  session_id = sid,
                  block_id = bid,
                })
                local is_dead = pok and perr == nil and type(proc) == "table" and proc.last_exit ~= nil
                local is_unowned = (b.owner == nil or b.owner == "")
                if is_dead and is_unowned then
                  pcall(target.srv.call, "block.close", { session_id = sid, block_id = bid })
                elseif not TRANSIENT_LABELS[label] then
                  local title = (label ~= "") and label or bid
                  local cwd = block_pwd(target.srv, sid, bid)
                  local state = block_status(target.srv, sid, bid, (pok and perr == nil) and proc or nil)
                  local subtitle = target.label .. " / " .. session_name
                  if cwd ~= "" then
                    subtitle = subtitle .. " | " .. cwd
                  end
                  local id = target.label .. "\t" .. sid .. "\t" .. bid
                  items[#items + 1] = {
                    id = id,
                    title = title,
                    subtitle = subtitle,
                    detail = state,
                    icon = target.is_local and "terminal" or "server",
                  }
                  entries[id] = {
                    host = target.label,
                    srv = target.srv,
                    is_local = target.is_local,
                    session_id = sid,
                    block_id = bid,
                    label = title,
                  }
                end
              end
            end
          end
        end
      end
    end)
  end

  return items, entries
end

local function promote_on_server(srv, sid, bid, win_label)
  pcall(srv.call, "session.attach", { session_id = sid })
  local blks, lerr = srv.call("session.list_blocks", { session_id = sid })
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
    local _, fwerr = srv.call("session.focus_window", { session_id = sid, window_id = target.window_id })
    if fwerr ~= nil then
      return nil, "session.focus_window failed: " .. tostring(fwerr)
    end
    local _, fberr = srv.call("session.focus_block", { session_id = sid, block_id = bid })
    if fberr ~= nil then
      return nil, "session.focus_block failed: " .. tostring(fberr)
    end
    return target.window_id, nil
  end

  local label = win_label
  if type(label) ~= "string" or label == "" then
    label = (type(target.label) == "string" and target.label ~= "") and target.label or "rexian"
  end

  local win, werr = srv.call("session.new_window", {
    session_id = sid,
    window_label = label,
    focus = true,
    layout = rex.layout.block{
      flavor = "com.superlogical.terminal.shell",
      label = label,
      options = {
        command = { "sh", "-c", "sleep 60" },
        exit = { on_completion = true },
      },
    },
  })
  if werr ~= nil or not win or not win.window_id then
    return nil, "session.new_window failed: " .. tostring(werr)
  end

  local carrier_wid = win.window_id
  local placeholder_bid = win.block_ids and win.block_ids[1]
  if type(placeholder_bid) ~= "string" or placeholder_bid == "" then
    pcall(srv.call, "session.close_window", { session_id = sid, window_id = carrier_wid })
    return nil, "carrier window missing placeholder block"
  end

  local _, merr = srv.call("session.move_block", {
    session_id = sid,
    block_id = bid,
    anchor_block_id = placeholder_bid,
    direction = "horizontal",
    side = "before",
  })
  if merr ~= nil then
    pcall(srv.call, "session.close_window", { session_id = sid, window_id = carrier_wid })
    return nil, tostring(merr)
  end

  pcall(srv.call, "block.close", { session_id = sid, block_id = placeholder_bid })
  local _, fwerr = srv.call("session.focus_window", { session_id = sid, window_id = carrier_wid })
  if fwerr ~= nil then
    return nil, "session.focus_window failed: " .. tostring(fwerr)
  end
  local _, fberr = srv.call("session.focus_block", { session_id = sid, block_id = bid })
  if fberr ~= nil then
    return nil, "session.focus_block failed: " .. tostring(fberr)
  end
  return carrier_wid, nil
end

local function extract_pick_id(chosen)
  if type(chosen) == "string" then
    return chosen
  end
  if type(chosen) == "table" then
    if type(chosen.id) == "string" then
      return chosen.id
    end
    if type(chosen.ids) == "table" and type(chosen.ids[1]) == "string" then
      return chosen.ids[1]
    end
    if type(chosen[1]) == "string" then
      return chosen[1]
    end
  end
  return nil
end

rex.action{
  name = "rexian_show_detached",
  title = "Rexian: Show Detached Workers...",
  description = "Pick a detached background block across hosts and open it in a tab on its host",
  category = "Rexian",
  keywords = "rexian detached worker block pane open show promote host",
  run = function(ctx, args)
    local items, entries = collect_detached_items(ctx)
    if #items == 0 then
      rex.ui.pick{
        title = "Detached Rexian Workers",
        placeholder = "No detached workers running",
        items = {
          {
            id = "__none__",
            title = "No detached workers running",
            icon = "terminal",
          },
        },
      }
      return nil
    end

    local chosen = rex.ui.pick{
      title = "Detached Rexian Workers",
      placeholder = "Filter by worker name, host, or path",
      items = items,
    }
    local chosen_id = extract_pick_id(chosen)
    if not chosen_id or chosen_id == "__none__" then
      return nil
    end

    local entry = entries[chosen_id]
    if not entry then
      return nil
    end

    local return_key = nil
    local prev_return_target = nil
    if ctx
      and type(ctx.session_id) == "string" and ctx.session_id ~= ""
      and type(ctx.block_id) == "string" and ctx.block_id ~= ""
      and ctx.block_id ~= entry.block_id
    then
      local origin_server = (type(ctx.server) == "string" and ctx.server ~= "") and ctx.server or nil
      local origin_srv = resolve_server_by_name(origin_server, ctx.server)
      local origin_wid = find_block_window(origin_srv, ctx.session_id, ctx.block_id)
      return_key = return_target_key(ctx.client_id, entry.block_id)
      prev_return_target = RETURN_TARGETS[return_key]
      RETURN_TARGETS[return_key] = {
        server = origin_server,
        session_id = ctx.session_id,
        window_id = origin_wid,
        block_id = ctx.block_id,
      }
    end

    local wid, perr = promote_on_server(entry.srv, entry.session_id, entry.block_id, entry.label)
    if perr ~= nil or not wid then
      if return_key ~= nil then
        RETURN_TARGETS[return_key] = prev_return_target
      end
      error(tostring(perr or "failed to open detached block"), 0)
    end

    if ctx and ctx.client_id then
      pcall(rex.client.queue, "session.select", {
        session_id = entry.session_id,
        window_id = wid,
      })
    end

    return {
      host = entry.host,
      session_id = entry.session_id,
      window_id = wid,
      block_id = entry.block_id,
    }
  end,
}

rex.action{
  name = "rexian_detach_pane",
  title = "Rexian: Detach Current Pane to Background",
  description = "Detach the focused pane from its window while keeping its process running",
  category = "Rexian",
  keywords = "rexian detach hide background pane block",
  run = function(ctx, args)
    local sid = (args and args.session_id) or (ctx and ctx.session_id)
    local bid = (args and args.block_id) or (ctx and ctx.block_id)
    if not sid or not bid then
      error("no focused pane to detach", 0)
    end

    local ctx_server = ctx and ctx.server
    local curr_server = (args and args.server) or ctx_server
    local curr_srv = resolve_server_by_name(curr_server, ctx_server)
    if not curr_srv then
      error("server not reachable: " .. tostring(curr_server), 0)
    end

    pcall(curr_srv.call, "session.attach", { session_id = sid })
    local _, err = curr_srv.call("session.detach_block", { session_id = sid, block_id = bid })
    if err ~= nil then
      error(tostring(err), 0)
    end

    local key = return_target_key(ctx and ctx.client_id, bid)
    local orig = RETURN_TARGETS[key]
    RETURN_TARGETS[key] = nil

    local restored = false
    local returned_to = nil
    if type(orig) == "table" and type(orig.session_id) == "string" and orig.session_id ~= "" then
      local orig_srv, orig_is_local = resolve_server_by_name(orig.server, ctx_server)
      if orig_srv ~= nil then
        local orig_wid = find_block_window(orig_srv, orig.session_id, orig.block_id)
        if orig_wid ~= nil then
          local _, fberr = orig_srv.call("session.focus_block", {
            session_id = orig.session_id,
            block_id = orig.block_id,
          })
          if fberr == nil then
            if ctx and ctx.client_id then
              pcall(rex.client.queue, "session.select", {
                session_id = orig.session_id,
                window_id = orig_wid,
              })
            end
            restored = true
            returned_to = {
              host = orig.server or local_host_label(),
              session_id = orig.session_id,
              window_id = orig_wid,
              block_id = orig.block_id,
            }
          end
        end
      elseif orig_is_local and ctx and ctx.client_id then
        local sel_args = { session_id = orig.session_id }
        if type(orig.window_id) == "string" and orig.window_id ~= "" then
          sel_args.window_id = orig.window_id
        end
        if pcall(rex.client.queue, "session.select", sel_args) then
          restored = true
          returned_to = {
            host = local_host_label(),
            session_id = orig.session_id,
            window_id = orig.window_id,
            block_id = orig.block_id,
          }
        end
      end
    end

    if not restored then
      if ctx and ctx.client_id then
        pcall(rex.client.queue, "client.navigate.back", {})
      else
        pcall(curr_srv.call, "focus_history.reverse", {})
      end
    end

    return {
      detached = true,
      host = (type(curr_server) == "string" and curr_server ~= "") and curr_server or local_host_label(),
      session_id = sid,
      block_id = bid,
      returned_to = returned_to,
    }
  end,
}
