/**
 * Advisor extension (explicit calls only, session-only state, no config writes).
 * Load with: pi -e ./tools/advisor/index.ts
 */

import type {
	ExtensionAPI,
	ExtensionCommandContext,
	ExtensionContext,
	ExtensionToolContext,
} from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";
import { createAdvisor } from "./advisor-core.mjs";

function createContext(ctx: ExtensionContext, pi: ExtensionAPI) {
	const registry = ctx.modelRegistry;
	const ui = ctx.ui;
	return {
		hasUI: ctx.hasUI,
		mode: ctx.mode,
		signal: ctx.signal,
		scopedModels: (ctx.scopedModels ?? []).map((entry) => entry.model),
		registry: {
			getAvailable: () => registry.getAvailable(),
			hasConfiguredAuth: (model: unknown) =>
				typeof registry.hasConfiguredAuth === "function" ? registry.hasConfiguredAuth(model) : true,
			complete: (model: unknown, request: unknown, options: unknown) =>
				registry.complete(model, request, options),
		},
		ui: {
			notify: (text: string, kind?: "info" | "warning" | "error") => {
				if (ctx.hasUI) {
					ui.notify(text, kind ?? "info");
					return;
				}
				const line = `${text}\n`;
				if (ctx.mode === "print") process.stdout.write(line);
				else process.stderr.write(line);
			},
			select: (title: string, options: string[]) => ui.select(title, options),
			confirm: (title: string, message: string) => ui.confirm(title, message),
			editor: (title: string, prefill: string) => ui.editor(title, prefill),
		},
		sessionEntries: () => ctx.sessionManager.getBranch(),
		appendEntry: (customType: string, data: unknown) => pi.appendEntry(customType, data),
		appendUsage: (record: unknown) => {
			const api = pi as unknown as { appendUsage?: (entry: unknown) => void };
			if (typeof api.appendUsage === "function") api.appendUsage(record);
		},
	};
}

export default function advisorExtension(pi: ExtensionAPI) {
	const advisor = createAdvisor();

	pi.on("session_start", async (_event, ctx) => {
		advisor.restore(createContext(ctx, pi));
	});
	pi.on("session_tree", async (_event, ctx) => {
		advisor.restore(createContext(ctx, pi));
	});

	pi.on("tool_call", async (event, ctx) => {
		if (event.toolName !== "advisor_ask") return;
		if (!ctx.hasUI) {
			return {
				block: true,
				reason:
					"Advisor tool requires interactive user consent. Run /advisor ask in TUI or RPC mode; no external request was sent.",
			};
		}
		return;
	});

	pi.registerCommand("advisor", {
		description: "Explicitly consult a configured model; lists models and sets a session default",
		async handler(args: string, ctx: ExtensionCommandContext) {
			const coreCtx = createContext(ctx, pi);
			const parsed = advisor.parseArgs(args);
			if (parsed.action === "enable-tool") {
				const active = pi.getActiveTools();
				if (!active.includes("advisor_ask")) pi.setActiveTools([...active, "advisor_ask"]);
				ctx.ui.notify(
					"Advisor tool enabled for this session. Every call still requires per-call user confirmation.",
					"info",
				);
				return;
			}
			if (parsed.action === "disable-tool") {
				pi.setActiveTools(pi.getActiveTools().filter((name) => name !== "advisor_ask"));
				ctx.ui.notify("Advisor tool disabled for this session.", "info");
				return;
			}
			await advisor.command(args, coreCtx);
		},
	});

	pi.registerTool({
		name: "advisor_ask",
		label: "Advisor Ask",
		description:
			"Request an independent review opinion from a configured advisor model. Requires per-call user confirmation; disabled by default.",
		defaultActive: false,
		parameters: Type.Object({
			prompt: Type.String({ description: "Minimized factual summary and numbered questions to review" }),
			model: Type.Optional(
				Type.String({ description: "One-time provider/model override; does not change the session default" }),
			),
		}),
		async execute(_toolCallId, params, signal, _onUpdate, ctx: ExtensionToolContext) {
			const coreCtx = createContext(ctx, pi);
			const outcome = await advisor.toolAsk(params, coreCtx, signal ?? ctx.signal);
			if ("isError" in outcome && outcome.isError) {
				return {
					content: [{ type: "text" as const, text: outcome.error }],
					details: { error: outcome.error },
					isError: true,
				};
			}
			return {
				content: [{ type: "text" as const, text: outcome.text }],
				details: { provider: "advisor" },
				usage: outcome.usage,
			};
		},
	});
}
