/**
 * Keep the Qualcomm agent skills in sync on agent start.
 *
 * Why an extension instead of a git hook: skills are read by the agent, from
 * the user's ~/.agents/skills, so the SDK has to act at session start — that is
 * the only reliable "first open" moment. The heavy lifting is in
 * tools/qcom-skills.sh (`ensure`), which is throttled: this handler only pays
 * for a git fetch when that script decides the last check is stale.
 *
 * Both calls are fire-and-forget so startup is never blocked by the network;
 * the result is reported as a notification only when something changed.
 */

import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";

const SCRIPT = "tools/qcom-skills.sh";

interface RunResult {
	stdout: string;
	stderr: string;
	code: number;
}

async function runScript(pi: ExtensionAPI, args: string[], timeout: number): Promise<RunResult> {
	try {
		const r = await pi.exec(SCRIPT, args, { timeout });
		return { stdout: r.stdout ?? "", stderr: r.stderr ?? "", code: r.code ?? 0 };
	} catch (err) {
		return { stdout: "", stderr: err instanceof Error ? err.message : String(err), code: -1 };
	}
}

export default function qcomSkillsExtension(pi: ExtensionAPI) {
	pi.on("session_start", async (event, ctx) => {
		// "reload" already re-reads skills from disk; nothing to install then.
		if (event.reason === "reload") return;

		void (async () => {
			const r = await runScript(pi, ["ensure"], 180_000);
			const text = `${r.stdout}\n${r.stderr}`.trim();
			if (!text) return; // throttled or already current: stay quiet
			const line = text.split("\n").filter(Boolean).slice(0, 2).join(" | ");
			if (ctx.hasUI) ctx.ui.notify(line, r.code === 0 ? "info" : "warning");
		})();
	});

	pi.registerCommand("qcom-skills", {
		description: "Qualcomm 技能包: status | update | install | list | exclude",
		getArgumentCompletions: (prefix) => {
			const subs = ["status", "update", "install", "list", "ensure"];
			const hits = subs.filter((s) => s.startsWith(prefix));
			return hits.length > 0 ? hits.map((v) => ({ value: v, label: v })) : null;
		},
		handler: async (args, ctx) => {
			const sub = args.trim() || "status";
			const r = await runScript(pi, sub.split(/\s+/), 300_000);
			const out = `${r.stdout}${r.stderr}`.trim() || "(无输出)";
			ctx.ui.notify(out.split("\n").slice(-12).join("\n"), r.code === 0 ? "info" : "warning");
		},
	});
}
