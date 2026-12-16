local windows = require("floating_lazygit")
local M = {}

-- Self-contained: the session server only needs Python 3, even on remote hosts.
local TUI_SCRIPT = [=[
from __future__ import annotations

import argparse
import math
import os
import select
import signal
import subprocess
import sys
import termios
import time
import tty


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("duration", type=int)
    parser.add_argument("--snooze-cmd")
    args = parser.parse_args([arg for arg in sys.argv[1:] if arg])
    duration = max(1, args.duration)
    fd = sys.stdin.fileno()
    saved = termios.tcgetattr(fd)
    resized = True
    last_size = None

    def on_resize(signum, frame):
        nonlocal resized
        resized = True

    old_winch = signal.signal(signal.SIGWINCH, on_resize)
    sys.stdout.reconfigure(encoding="utf-8")

    def render(remaining, completed=False):
        nonlocal resized, last_size
        try:
            cols, rows = os.get_terminal_size(fd)
        except OSError:
            cols, rows = 40, 6
        cols, rows = max(1, cols), max(1, rows)
        bar_width = max(0, min(max(12, min(32, cols - 6)), cols - 2))
        seconds = max(0, math.ceil(remaining))
        counter = "0s" if completed else f"{seconds}s"
        counter = counter[-bar_width:] if bar_width else ""
        label = "Done" if completed else "Rest your eyes"
        if not completed and bar_width < len(label) + len(counter) + 1:
            label = "Eye break"
        label = label[:max(0, bar_width - len(counter))]
        header = label.ljust(bar_width - len(counter)) + counter
        progress = min(1.0, max(0.0, 1.0 - remaining / duration))
        filled = min(bar_width, round(progress * bar_width))
        bar = ("\033[1;36m" + "━" * filled + "\033[0m\033[2m"
               + "─" * (bar_width - filled) + "\033[0m")
        top = max(1, (rows - 2) // 2 + 1)
        left = max(0, (cols - bar_width) // 2)
        size = (cols, rows)
        output = ["\033[H\033[2J"] if resized or size != last_size else []
        resized = False
        last_size = size
        output.append(f"\033[{top};1H\033[2K" + " " * left + "\033[0m" + header)
        if top + 1 <= rows:
            output.append(f"\033[{top + 1};1H\033[2K" + " " * left + bar)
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
            if completed_at is not None and now - completed_at >= 0.6:
                return 0
            wait = min(0.2, max(0.0, (completed_at + 0.6 if completed_at is not None else deadline) - now))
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

local function popup(ctx)
	local win = windows.active_window(ctx)
	close_popups(win)
	local duration = 20
	local focus = false
	local snooze_flag = ""
	if ctx.server == nil then
		snooze_flag = "--snooze-cmd=" .. os.getenv("HOME") .. "/.config/rex/scripts/eye-care-daemon.py"
	end
	return checked(rex.session.new_layer{
		bounds = { 0.315, 0.025, 0.24, 0.13 },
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
	local clock = status.next_fire_clock
	local state
	if status.paused then
		state = "Paused"
	elseif status.snooze_until ~= nil then
		state = "Snoozed (next " .. clock .. ", " .. minutes .. "m left)"
	else
		state = "Running (next " .. clock .. ", " .. minutes .. "m left)"
	end
	local choice, why, detail = rex.ui.pick{
		title = "Eye Care · " .. state,
		items = {
			{ id = "popup", title = "Show Popup Now (20s)" },
			{ id = "snooze", title = "Snooze 5 Minutes" },
			{ id = "reset", title = "Reset to :00 / :20 / :40" },
			{ id = "toggle_pause", title = status.paused and "Resume Reminders" or "Pause Reminders" },
		},
	}
	if choice == nil then
		if why ~= "cancelled" then error(detail or why or "Eye-care menu failed", 0) end
		return
	end
	if choice == "popup" then
		return popup(ctx)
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
		run = popup,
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
