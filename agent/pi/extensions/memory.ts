// Inject shared memory once per active branch and offer a read-only browser.
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { execFile, execFileSync } from "node:child_process";
import { homedir } from "node:os";
import { join } from "node:path";

const MEMORY_CTL = join(homedir(), ".agent/bin/memory-ctl");
const CUSTOM_TYPE = "agent-memory-startup";

function run(args: string[], cwd: string): string {
	return execFileSync(MEMORY_CTL, args, { cwd, encoding: "utf8", timeout: 3000, maxBuffer: 128 * 1024 }).trim();
}

interface MemoryStatus {
	root: string;
	global_entries: number;
	available_projects: Record<string, number>;
}
interface MemoryPage {
	entries: { name: string; description: string }[];
	next_offset: number | null;
	total: number;
}

export default function memoryExtension(pi: ExtensionAPI) {
	pi.on("session_start", (_event, ctx) => {
		try {
			if (process.env.REXIAN_CHILD !== "1") return;
			const sid = ctx.sessionManager.getSessionId();
			if (sid) execFile(MEMORY_CTL, ["record-child", sid], { timeout: 3000 }, () => {});
		} catch {}
	});

	pi.on("before_agent_start", (_event, ctx) => {
		try {
			const isChild = process.env.REXIAN_CHILD === "1";
			const exists = ctx.sessionManager.getBranch().some((entry) => {
				if (entry.type !== "custom_message" || entry.customType !== CUSTOM_TYPE) return false;
				const details = entry.details as { cwd?: string; isChild?: boolean } | undefined;
				return details?.cwd === ctx.cwd && details?.isChild === isChild;
			});
			if (exists) return;
			const content = run(["inject", "--cwd", ctx.cwd, "--format", "plain"], ctx.cwd);
			if (!content) return;
			return { message: { customType: CUSTOM_TYPE, content, display: false, details: { version: 2, cwd: ctx.cwd, isChild } } };
		} catch {}
	});

	pi.registerCommand("memory", {
		description: "Show shared memory status and browse entries (read-only)",
		handler: async (_args, ctx) => {
			try {
				const status = JSON.parse(run(["status"], ctx.cwd)) as MemoryStatus;
				const projects = Object.keys(status.available_projects);
				ctx.ui.notify(`Memory: ${status.global_entries} global entries; ${projects.length} projects\n${status.root}`, "info");
				if (!ctx.hasUI) return;
				const scopes = process.env.REXIAN_CHILD === "1" ? projects : ["global", ...projects.map((key) => `project: ${key}`)];
				if (!scopes.length) { ctx.ui.notify("No readable memory scopes", "info"); return; }
				const choice = await ctx.ui.select("Browse memory (read-only)", scopes);
				if (!choice) return;
				const scope = choice === "global" ? ["--scope", "global"] : ["--scope", "project", "--project", choice.replace(/^project: /, "")];
				let offset = 0;
				for (;;) {
					const page = JSON.parse(run(["list", ...scope, "--offset", String(offset)], ctx.cwd)) as MemoryPage;
					const labels = page.entries.map((entry) => `${entry.name}: ${entry.description}`);
					const options = [...labels];
					if (page.next_offset !== null) options.push("Next page");
					if (offset > 0) options.push("First page");
					if (!options.length) { ctx.ui.notify("No entries in this scope", "info"); return; }
					const selected = await ctx.ui.select(`Memory entries (${page.total}; read-only)`, options);
					if (!selected) return;
					if (selected === "Next page") { offset = page.next_offset!; continue; }
					if (selected === "First page") { offset = 0; continue; }
					const entry = page.entries[labels.indexOf(selected)];
					if (!entry) return;
					const value = JSON.parse(run(["read", ...scope, "--name", entry.name], ctx.cwd)) as { description: string; body: string };
					// The editor is only a viewer: its return value is never written anywhere.
					await ctx.ui.editor(`${entry.name} (read-only; changes are not saved)`, `${value.description}\n\n${value.body}`);
				}
			} catch {
				ctx.ui.notify("Memory unavailable; no files were changed", "warning");
			}
		},
	});
}
