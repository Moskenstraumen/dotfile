local windows = require("floating_lazygit")
local M = {}

-- Self-contained: the session server only needs Python 3, even on remote hosts.
local TUI_SCRIPT = [=[
from __future__ import annotations

import argparse
import math
import os
import select
import shutil
import signal
import subprocess
import sys
import termios
import time
import tty
import unicodedata


def display_width(text):
    return sum(0 if unicodedata.combining(ch) else
               2 if unicodedata.east_asian_width(ch) in ("W", "F") else 1
               for ch in text)


def fit_line(text, limit):
    result = []
    used = 0
    for ch in text:
        width = display_width(ch)
        if used + width > limit:
            break
        result.append(ch)
        used += width
    return "".join(result)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("duration", type=int)
    parser.add_argument("--snooze-cmd")
    args = parser.parse_args([arg for arg in sys.argv[1:] if arg])
    duration = max(1, args.duration)
    fd = sys.stdin.fileno()
    saved = termios.tcgetattr(fd)
    resized = True

    def on_resize(signum, frame):
        nonlocal resized
        resized = True

    old_winch = signal.signal(signal.SIGWINCH, on_resize)
    sys.stdout.reconfigure(encoding="utf-8")

    def render(remaining, completed=False):
        nonlocal resized
        cols, rows = shutil.get_terminal_size(fallback=(44, 8))
        cols, rows = max(1, cols), max(1, rows)
        seconds = max(0, math.ceil(remaining))
        bar_size = max(10, min(28, cols - 12))
        progress = min(1.0, max(0.0, 1.0 - remaining / duration))
        units = min(bar_size * 8, int(progress * bar_size * 8))
        full, fraction = divmod(units, 8)
        partial = "▏▎▍▌▋▊▉"[fraction - 1] if fraction else ""
        bar = "█" * full + partial + "░" * (bar_size - full - bool(fraction))
        lines = [
            ("护眼提醒 · 20-20-20", "1;36"),
            ("休息完成 ✓" if completed else f"远眺放松 · 剩余 {seconds}s", ""),
            (f"{bar}  {seconds}s", "36"),
        ]
        if rows >= 5:
            hint = "[s] 推迟5m  [q/Esc] 关闭" if args.snooze_cmd else "[q/Esc] 提前关闭"
            lines.append((hint, "2"))
        lines = lines[:rows]
        top = max(1, (rows - len(lines)) // 2 + 1)
        output = ["\033[H\033[2J"] if resized else []
        resized = False
        for index, (text, style) in enumerate(lines):
            # Leave the final column unused so terminals never enter autowrap.
            text = fit_line(text, max(0, cols - 1))
            left = max(0, (cols - display_width(text)) // 2)
            output.append(f"\033[{top + index};1H\033[2K" + " " * left)
            output.append(f"\033[{style}m" + text + "\033[0m")
        sys.stdout.write("".join(output))
        sys.stdout.flush()

    try:
        tty.setcbreak(fd)
        # Read Ctrl-C as a key even when a PTY has no controlling process group.
        modes = termios.tcgetattr(fd)
        modes[3] &= ~termios.ISIG
        termios.tcsetattr(fd, termios.TCSANOW, modes)
        sys.stdout.write("\033[?25l")
        deadline = time.monotonic() + duration
        completed_at = None
        while True:
            now = time.monotonic()
            remaining = max(0.0, deadline - now)
            if remaining == 0 and completed_at is None:
                completed_at = now
            render(remaining, completed_at is not None)
            if completed_at is not None and now - completed_at >= 0.7:
                return 0
            wait = min(0.2, max(0.0, (completed_at + 0.7 if completed_at is not None else deadline) - now))
            readable, _, _ = select.select([fd], [], [], wait)
            if readable:
                keys = os.read(fd, 64)
                if not keys or any(key in keys for key in (b"q", b"Q", b"\x1b", b"\r", b"\n", b"\x03")):
                    return 0
                if args.snooze_cmd and (b"s" in keys or b"S" in keys):
                    subprocess.Popen(
                        ["/usr/bin/python3", args.snooze_cmd, "snooze", "5"],
                        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL, start_new_session=True,
                    )
                    return 0
    except KeyboardInterrupt:
        return 0
    finally:
        try:
            termios.tcsetattr(fd, termios.TCSANOW, saved)
        finally:
            signal.signal(signal.SIGWINCH, old_winch)
            sys.stdout.write("\033[0m\033[?25h")
            sys.stdout.flush()


if __name__ == "__main__":
    sys.exit(main())
]=]

local function checked(result, err)
	if err ~= nil then error(err, 0) end
	return result
end

local function daemon_command(...)
	local command = {
		"/usr/bin/python3",
		os.getenv("HOME") .. "/.config/rex/scripts/eye-care-daemon.py",
	}
	for _, arg in ipairs({...}) do command[#command + 1] = tostring(arg) end
	local result = checked(rex.exec(command, { timeout = 8 }))
	if not result.ok then error(result.stderr or "Eye-care command failed", 0) end
	return result.stdout
end

local function close_popups(win)
	for _, layer in ipairs(win.layers or {}) do
		if layer.kind == "floating" then
			for _, block in ipairs(layer.blocks or {}) do
				if block.label == "eye-care" then
					checked(rex.session.close_layer{ layer_id = layer.layer_id })
					break
				end
			end
		end
	end
end

local function popup(ctx, args)
	local win = windows.active_window(ctx)
	close_popups(win)
	local duration = args.duration or 20
	if duration < 1 then error("duration must be positive", 0) end
	local focus = args.focus == true
	local snooze_flag = ""
	if ctx.server == nil then
		snooze_flag = "--snooze-cmd=" .. os.getenv("HOME") .. "/.config/rex/scripts/eye-care-daemon.py"
	end
	return checked(rex.session.new_layer{
		bounds = { 0.36, 0.025, 0.28, 0.16 },
		focus = focus,
		window_id = win.window_id,
		layout = { block = {
			flavor = "com.superlogical.terminal.shell",
			label = "eye-care",
			options = {
				command = { "python3", "-c", TUI_SCRIPT, tostring(duration), snooze_flag },
				exit = { on_completion = true, quick_exit_threshold_ms = 0 },
			},
		} },
	})
end

local function snooze(ctx, args)
	close_popups(windows.active_window(ctx))
	daemon_command("snooze", args.minutes or 5)
end

local function pause(ctx)
	close_popups(windows.active_window(ctx))
	daemon_command("pause")
end

local function resume()
	daemon_command("resume")
end

local function panel(ctx)
	local status = checked(rex.json.decode(daemon_command("status", "--json")))
	local minutes = math.ceil((status.remaining_sec or 0) / 60)
	local state
	if status.paused then
		state = "已暂停"
	elseif status.snooze_until ~= nil then
		state = "推迟中（剩余 " .. minutes .. " 分钟）"
	else
		state = "运行中（剩余 " .. minutes .. " 分钟）"
	end
	local choice, why, detail = rex.ui.pick{
		title = "Eye Care · " .. state,
		items = {
			{ id = "popup", title = "立即弹出护眼提醒 (20 秒)" },
			{ id = "snooze", title = "推迟 5 分钟" },
			{ id = "reset", title = "重新开始 20 分钟计时" },
			{ id = "toggle_pause", title = status.paused and "恢复提醒" or "暂停提醒" },
		},
	}
	if choice == nil then
		if why ~= "cancelled" then error(detail or why or "Eye-care menu failed", 0) end
		return
	end
	if choice == "popup" then
		return popup(ctx, {})
	elseif choice == "snooze" then
		snooze(ctx, {})
	elseif choice == "reset" then
		close_popups(windows.active_window(ctx))
		daemon_command("reset")
	elseif choice == "toggle_pause" then
		if status.paused then resume() else pause(ctx) end
	end
end

function M.register()
	rex.action{
		name = "eye_care_popup", title = "Eye Care: Show Popup", category = "Widgets",
		args = { duration = "integer?", focus = "boolean?" }, run = popup,
	}
	rex.action{
		name = "eye_care_panel", title = "Eye Care: Control Panel", category = "Widgets",
		keywords = "eye care rest break timer status pause resume snooze", run = panel,
	}
	rex.action{
		name = "eye_care_snooze", title = "Eye Care: Snooze 5 Minutes", category = "Widgets",
		args = { minutes = "integer?" }, run = snooze,
	}
	rex.action{
		name = "eye_care_pause", title = "Eye Care: Pause Reminders", category = "Widgets", run = pause,
	}
	rex.action{
		name = "eye_care_resume", title = "Eye Care: Resume Reminders", category = "Widgets", run = resume,
	}
	rex.action{
		name = "eye_care_dismiss", title = "Eye Care: Dismiss Popup", category = "Widgets",
		run = function(ctx) close_popups(windows.active_window(ctx)) end,
	}
end

return M
