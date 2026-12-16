local M = {}

local function checked(result, err)
	if err ~= nil then error(err, 0) end
	return result
end

local function normalize_cwd(cwd)
	if type(cwd) ~= "string" or cwd == "" then return nil end
	if cwd:match("^/+$") then return "/" end
	return (cwd:gsub("/+$", ""))
end

function M.get_block_cwd(block_id)
	if block_id == nil then return nil end
	local b = rex.block(block_id)
	if b == nil then return nil end
	local proc = b:process{}
	if proc ~= nil then
		local cwd = normalize_cwd(proc.foreground and proc.foreground.cwd)
			or normalize_cwd(proc.child and proc.child.cwd)
		if cwd ~= nil then return cwd end
		local ancestors = proc.ancestors or {}
		for i = #ancestors, 1, -1 do
			cwd = normalize_cwd(ancestors[i].cwd)
			if cwd ~= nil then return cwd end
		end
	end
	local result = b:pwd{}
	local pwd = result and result.pwd
	if type(pwd) == "string" and pwd:match("^file://") then
		pwd = pwd:gsub("^file://[^/]*", ""):gsub("%%(%x%x)", function(hex)
			return string.char(tonumber(hex, 16))
		end)
	end
	return normalize_cwd(pwd)
end

function M.active_window(ctx)
	local view = checked(rex.session.view{})
	for _, win in ipairs(view.windows or {}) do
		if view.active_window_id ~= nil and win.window_id == view.active_window_id then
			return win
		end
	end
	if ctx.block_id ~= nil then
		for _, win in ipairs(view.windows or {}) do
			for _, layer in ipairs(win.layers or {}) do
				for _, block in ipairs(layer.blocks or {}) do
					if block.block_id == ctx.block_id then return win end
				end
			end
		end
	end
	error("No active Rex window", 0)
end

local function toggle(ctx)
	local win = M.active_window(ctx)
	local lg_layer, lg_block_id
	for _, layer in ipairs(win.layers or {}) do
		if layer.kind == "floating" then
			for _, block in ipairs(layer.blocks or {}) do
				if block.label == "lazygit" then
					lg_layer, lg_block_id = layer, block.block_id
					break
				end
			end
		end
		if lg_layer ~= nil then break end
	end

	local target_cwd
	if lg_layer ~= nil then
		if lg_layer.state ~= "minimized" then
			return checked(rex.session.set_layer_state{
				layer_id = lg_layer.layer_id, state = "minimized",
			})
		end
		if ctx.block_id ~= nil and ctx.block_id ~= lg_block_id then
			target_cwd = M.get_block_cwd(ctx.block_id)
		end
		local lg_cwd = M.get_block_cwd(lg_block_id)
		if target_cwd == nil or lg_cwd == nil or target_cwd == lg_cwd then
			return checked(rex.session.set_layer_state{
				layer_id = lg_layer.layer_id, state = "normal", focus = true,
			})
		end
		checked(rex.session.close_layer{ layer_id = lg_layer.layer_id })
	else
		target_cwd = M.get_block_cwd(ctx.block_id)
	end

	local options = {
		command = { "lazygit" },
		exit = { on_completion = true, quick_exit_threshold_ms = 250 },
	}
	if target_cwd ~= nil then options.cwd = target_cwd end
	return checked(rex.session.new_layer{
		bounds = { 0.05, 0.05, 0.90, 0.90 },
		focus = true,
		window_id = win.window_id,
		layout = { block = {
			flavor = "com.superlogical.terminal.shell",
			label = "lazygit",
			options = options,
		} },
	})
end

function M.register()
	rex.action{
		name = "floating_lazygit",
		title = "Toggle Floating Lazygit",
		category = "Widgets",
		keywords = "git lazygit float floating popup",
		run = toggle,
	}
end

return M
