/**
 * Pure advisor logic: model discovery, session-only default, per-call override,
 * per-call consent and call error handling. No Pi config files are written.
 */

export const SYSTEM_PROMPT =
	"You are a senior Linux kernel and embedded driver review advisor. Reply only with review comments in Chinese, at most 400 Chinese characters, focused on root causes and the minimal fix. Do not restate background or use pleasantries.";

export const DEFAULT_TIMEOUT_MS = 90_000;
export const MAX_PROMPT_CHARS = 8000;
export const MAX_PROMPT_BYTES = 16384;

const SECRET_PATTERNS = [
	{ pattern: /-----BEGIN [A-Z ]*PRIVATE KEY-----/, reason: "private key block" },
	{
		pattern:
			/\b(?:sk-[A-Za-z0-9_-]{16,}|sk-ant-[A-Za-z0-9_-]{16,}|ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|xox[baprs]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16})\b/,
		reason: "API key or token",
	},
	{
		pattern: /\bBearer\s+[A-Za-z0-9._~+/-]{16,}/i,
		reason: "Bearer token",
	},
	{
		pattern:
			/\b(?:[A-Z][A-Z0-9_]*)?(?:API_KEY|TOKEN|SECRET|PASSWORD|CREDENTIAL[A-Z0-9_]*)\s*=\s*\S+/,
		reason: "credential assignment",
	},
	{
		pattern: /"(?:apiKey|access_token|refresh_token|client_secret)"\s*:\s*"[^"]+"/i,
		reason: "credential JSON field",
	},
];

export function detectSensitiveText(text) {
	for (const { pattern, reason } of SECRET_PATTERNS) {
		if (pattern.test(text)) return reason;
	}
	return undefined;
}


export function validatePrompt(raw) {
	const prompt = typeof raw === "string" ? raw.trim() : "";
	if (!prompt) return { ok: false, empty: true, error: "empty prompt" };
	if (prompt.length > MAX_PROMPT_CHARS) {
		return { ok: false, error: `prompt exceeds ${MAX_PROMPT_CHARS} characters (got ${prompt.length})` };
	}
	const bytes = new TextEncoder().encode(prompt).length;
	if (bytes > MAX_PROMPT_BYTES) {
		return { ok: false, error: `prompt exceeds ${MAX_PROMPT_BYTES} UTF-8 bytes (got ${bytes})` };
	}
	const sensitive = detectSensitiveText(prompt);
	if (sensitive) return { ok: false, secret: sensitive, error: `prompt matches a ${sensitive} pattern` };
	return { ok: true, text: prompt };
}

function promptFailureMessage(validation, emptyMessage) {
	if (validation.empty) return emptyMessage;
	if (validation.secret) {
		return `Advisor refused: prompt matches a best-effort ${validation.secret} pattern; pattern checks cannot detect arbitrary secrets. Remove sensitive data and retry.`;
	}
	return `Advisor rejected: ${validation.error}.`;
}

export function modelKey(model) {
	return `${model.provider}/${model.id}`;
}

export function extractText(message) {
	const content = message?.content;
	if (typeof content === "string") return content.trim();
	if (!Array.isArray(content)) return "";
	return content
		.filter(
			(block) =>
				block &&
				typeof block === "object" &&
				block.type === "text" &&
				typeof block.text === "string",
		)
		.map((block) => block.text)
		.join("\n")
		.trim();
}

export function parseArgs(raw) {
	let rest = String(raw ?? "").trim();
	if (!rest) return { action: "help" };
	const first = rest.split(/\s+/, 1)[0];
	if (first === "help" || first === "--help" || first === "-h") return { action: "help" };
	if (first === "list" || first === "models") return { action: "list" };
	if (first === "clear" || first === "reset") return { action: "clear" };
	if (first === "enable-tool") return { action: "enable-tool" };
	if (first === "disable-tool") return { action: "disable-tool" };
	if (first === "set" || first === "default") {
		return { action: "set", modelSpec: rest.slice(first.length).trim() };
	}
	if (first === "ask") rest = rest.slice(first.length).trimStart();
	if (/^--yes(?:\s|$)/.test(rest)) {
		return { action: "ask", prompt: "", modelSpec: undefined, malformed: "--yes is not supported; interactive consent is required" };
	}
	if (rest.startsWith("--model=")) {
		return { action: "ask", prompt: "", modelSpec: undefined, malformed: "--model= is not supported; use --model <provider/model>" };
	}
	let modelSpec;
	if (rest.startsWith("--model")) {
		const after = rest.slice("--model".length);
		if (!after.trim()) return { action: "ask", prompt: "", modelSpec: undefined, malformed: "--model needs <provider/model>" };
		const match = after.match(/^\s*(\S+)(?:\s+|$)/);
		if (!match) return { action: "ask", prompt: "", modelSpec: undefined, malformed: "--model needs <provider/model>" };
		modelSpec = match[1];
		rest = after.slice(match[0].length).trimStart();
	}
	return { action: "ask", prompt: rest.trim(), modelSpec };
}

const HELP_TEXT = [
	"Advisor usage (explicit calls only, session-only default, config files untouched):",
	"  /advisor list                         list usable configured models",
	"  /advisor set <provider/model>         set session default",
	"  /advisor clear                        clear session default/unavailable marks",
	"  /advisor ask [--model provider/model] <prompt>",
	"  /advisor enable-tool | disable-tool   allow the model to request advisor_ask (still consent-gated)",
	"Listing reflects configured credentials only, not endpoint reachability or working inference.",
	"Prompt pattern checks are best-effort and cannot detect arbitrary credentials or URLs; review before sending.",
].join("\n");

export function createAdvisor(options = {}) {
	const timeoutMs = options.timeoutMs ?? DEFAULT_TIMEOUT_MS;
	const now = options.now ?? (() => Date.now());
	const makeId = options.makeId ?? (() => `${now()}-${Math.random().toString(36).slice(2)}`);
	const state = {
		defaultKey: null,
		defaultRevision: 0,
		unavailable: new Map(),
	};

	function restore(ctx) {
		state.defaultRevision += 1;
		state.defaultKey = null;
		state.unavailable.clear();
		let entries = [];
		try {
			entries = ctx.sessionEntries?.() ?? [];
		} catch {
			entries = [];
		}
		for (const entry of entries) {
			if (!entry || entry.type !== "custom" || entry.customType !== "advisor-default") continue;
			const data = entry.data;
			if (data && typeof data.provider === "string" && typeof data.modelId === "string") {
				state.defaultKey = `${data.provider}/${data.modelId}`;
			} else if (data && data.provider === null) {
				state.defaultKey = null;
			}
		}
	}

	function append(ctx, data) {
		try {
			ctx.appendEntry?.("advisor-default", data);
		} catch {
			// Session metadata is best-effort; it never blocks the main action.
		}
	}

	function safeAppendCall(ctx, data) {
		try {
			ctx.appendEntry?.("advisor-call", data);
		} catch {
			// Session metadata is best-effort; it never blocks the main action.
		}
	}

	function commitDefault(ctx, model, expectedRevision) {
		if (expectedRevision !== undefined && expectedRevision !== state.defaultRevision) return false;
		const key = modelKey(model);
		state.defaultKey = key;
		state.defaultRevision += 1;
		state.unavailable.delete(key);
		append(ctx, { provider: model.provider, modelId: model.id });
		return true;
	}

	function candidates(ctx) {
		let models;
		try {
			models = ctx.registry.getAvailable();
		} catch {
			return { error: "could not list models" };
		}
		if (!Array.isArray(models)) {
			return { error: "model registry returned no model list" };
		}
		const seen = new Set();
		let list = [];
		for (const model of models) {
			if (!model || typeof model.provider !== "string" || typeof model.id !== "string") continue;
			if (model.type && model.type !== "chat") continue;
			const key = modelKey(model);
			if (seen.has(key)) continue;
			seen.add(key);
			list.push(model);
		}
		const scoped = ctx.scopedModels;
		if (Array.isArray(scoped) && scoped.length > 0) {
			const allowed = new Set(
				scoped
					.filter((m) => m && typeof m.provider === "string" && typeof m.id === "string")
					.map(modelKey),
			);
			list = list.filter((model) => allowed.has(modelKey(model)));
		}
		if (typeof ctx.registry.hasConfiguredAuth === "function") {
			list = list.filter((model) => {
				try {
					return Boolean(ctx.registry.hasConfiguredAuth(model));
				} catch {
					return false;
				}
			});
		}
		list.sort((a, b) => modelKey(a).localeCompare(modelKey(b)));
		return { models: list };
	}

	function listLines(list) {
		return list.map((model) => {
			const key = modelKey(model);
			const tags = [];
			if (key === state.defaultKey) tags.push("default");
			const reason = state.unavailable.get(key);
			if (reason) tags.push(`unavailable this session: ${reason}`);
			return tags.length ? `${key} [${tags.join(", ")}]` : key;
		});
	}

	async function list(ctx) {
		const found = candidates(ctx);
		if (found.error) {
			ctx.ui.notify(`Advisor ${found.error}`, "error");
			return;
		}
		if (found.models.length === 0) {
			ctx.ui.notify(
				"No advisor models available in current scope. Check /login, models.json, or /scoped-models.",
				"warning",
			);
			return;
		}
		ctx.ui.notify(
			`Advisor models (session default: ${state.defaultKey ?? "none"}):\n${listLines(found.models).join("\n")}\nListing reflects configured credentials only, not endpoint reachability or working inference.`,
			"info",
		);
	}

	async function setDefault(spec, ctx) {
		const key = String(spec ?? "").trim();
		if (!key) {
			ctx.ui.notify("Usage: /advisor set <provider/model>.", "error");
			return;
		}
		const found = candidates(ctx);
		if (found.error) {
			ctx.ui.notify(`Advisor ${found.error}`, "error");
			return;
		}
		const model = found.models.find((m) => modelKey(m) === key);
		if (!model) {
			ctx.ui.notify(`Advisor model "${key}" is not available in current scope. Run /advisor list.`, "error");
			return;
		}
		commitDefault(ctx, model, undefined);
		ctx.ui.notify(`Session advisor default set to ${key} (session only; no config file changed).`, "info");
	}

	async function clear(ctx) {
		state.defaultKey = null;
		state.defaultRevision += 1;
		state.unavailable.clear();
		append(ctx, { provider: null, modelId: null });
		ctx.ui.notify("Advisor session default and unavailable marks cleared. Config files were not changed.", "info");
	}

	async function resolveModel(ctx, list, overrideSpec) {
		if (overrideSpec) {
			const chosen = list.find((m) => modelKey(m) === overrideSpec);
			if (!chosen) {
				ctx.ui.notify(
					`Advisor model "${overrideSpec}" is not available in current scope. Available: ${list.map(modelKey).join(", ") || "none"}.`,
					"error",
				);
				return undefined;
			}
			state.unavailable.delete(modelKey(chosen));
			return { model: chosen, pendingDefaultRevision: undefined };
		}
		if (state.defaultKey) {
			const chosen = list.find((m) => modelKey(m) === state.defaultKey);
			if (chosen && !state.unavailable.has(modelKey(chosen))) {
				return { model: chosen, pendingDefaultRevision: undefined };
			}
			if (!chosen) {
				state.defaultKey = null;
				state.defaultRevision += 1;
			}
		}
		if (list.length === 0) {
			ctx.ui.notify("Advisor: no usable models available.", "error");
			return undefined;
		}
		if (typeof ctx.ui?.select !== "function") {
			ctx.ui.notify("Advisor interactive model selection is unavailable; nothing was sent.", "error");
			return undefined;
		}
		const pendingDefaultRevision = state.defaultRevision;
		const labels = listLines(list);
		let picked;
		try {
			picked = await ctx.ui.select("Choose advisor model:", labels);
		} catch {
			ctx.ui.notify("Advisor model selection failed; nothing was sent.", "error");
			return undefined;
		}
		if (picked === undefined) {
			ctx.ui.notify("Advisor model selection cancelled; nothing was sent.", "info");
			return undefined;
		}
		const index = labels.indexOf(picked);
		if (index < 0 || !list[index]) {
			ctx.ui.notify("Advisor model selection failed; nothing was sent.", "error");
			return undefined;
		}
		return { model: list[index], pendingDefaultRevision };
	}

	function buildRequest(prompt) {
		return {
			systemPrompt: SYSTEM_PROMPT,
			messages: [
				{
					role: "user",
					content: [{ type: "text", text: prompt }],
					timestamp: now(),
				},
			],
		};
	}

	function payloadPreview(model, prompt) {
		return [
			`Destination: ${modelKey(model)}`,
			"",
			"System prompt:",
			SYSTEM_PROMPT,
			"",
			"User prompt (exact text sent):",
			prompt,
		].join("\n");
	}

	async function runWithDeadline(ctx, model, prompt, outerSignal) {
		if (outerSignal?.aborted) return { kind: "cancelled", invoked: false };
		const controller = new AbortController();
		let timer;
		let removeOuter;
		let settled = false;
		return await new Promise((resolvePromise) => {
			let invoked = false;
			const cleanup = () => {
				if (timer !== undefined) {
					clearTimeout(timer);
					timer = undefined;
				}
				if (removeOuter) {
					removeOuter();
					removeOuter = undefined;
				}
			};
			const finish = (value) => {
				if (settled) return;
				settled = true;
				cleanup();
				resolvePromise(value);
			};
			if (outerSignal && typeof outerSignal.addEventListener === "function") {
				const onOuterAbort = () => {
					controller.abort();
					finish({ kind: "cancelled", invoked });
				};
				outerSignal.addEventListener("abort", onOuterAbort, { once: true });
				removeOuter = () => outerSignal.removeEventListener?.("abort", onOuterAbort);
			}
			timer = setTimeout(() => {
				controller.abort();
				finish({ kind: "timeout", invoked });
			}, timeoutMs);
			const providerPromise = Promise.resolve().then(() => {
				if (outerSignal?.aborted) {
					controller.abort();
					finish({ kind: "cancelled", invoked: false });
					return undefined;
				}
				invoked = true;
				return ctx.registry.complete(model, buildRequest(prompt), {
					signal: controller.signal,
					sessionId: makeId(),
					cacheRetention: "none",
				});
			});
			providerPromise.then(
				(result) => finish({ kind: "ok", invoked, result }),
				(error) => finish({ kind: "error", invoked, error }),
			);
			providerPromise.catch(() => {});
		});
	}

	async function invoke(ctx, model, list, prompt, outerSignal) {
		const key = modelKey(model);
		const started = now();
		const settlement = await runWithDeadline(ctx, model, prompt, outerSignal);
		const durationMs = now() - started;
		const result = settlement.result;
		let status = "ok";
		let detail = "";
		let text = "";
		let usage;
		if (settlement.kind === "timeout") {
			status = "timeout";
			detail = "request timed out";
		} else if (settlement.kind === "cancelled") {
			status = "cancelled";
		} else if (settlement.kind === "error") {
			status = outerSignal?.aborted ? "cancelled" : "error";
			detail = status === "error" ? "provider error" : "";
		} else if (!result) {
			status = outerSignal?.aborted ? "cancelled" : "error";
			detail = status === "error" ? "empty provider result" : "";
		} else if (result.stopReason === "error") {
			status = "error";
			detail = "provider error";
		} else if (result.stopReason === "aborted") {
			status = "cancelled";
		} else {
			text = extractText(result);
			usage = result.usage;
			if (!text) {
				status = "error";
				detail = "empty response text";
			}
		}

		if (status === "ok") {
			state.unavailable.delete(key);
			safeAppendCall(ctx, {
				provider: model.provider,
				model: model.id,
				status,
				durationMs,
				promptChars: prompt.length,
				responseChars: text.length,
			});
			if (usage) {
				try {
					ctx.appendUsage?.({ kind: "advisor", provider: model.provider, model: model.id, usage });
				} catch {
					// Usage accounting is best-effort.
				}
			}
			return { ok: true, text, usage, durationMs };
		}
		if (status === "cancelled") {
			if (!settlement.invoked) return { ok: false, cancelled: true, error: "cancelled" };
			safeAppendCall(ctx, { provider: model.provider, model: model.id, status, durationMs });
			return { ok: false, cancelled: true, error: "cancelled" };
		}
		state.unavailable.set(key, detail || status);
		safeAppendCall(ctx, { provider: model.provider, model: model.id, status, durationMs });
		const alternatives = list
			.filter((candidate) => modelKey(candidate) !== key && !state.unavailable.has(modelKey(candidate)))
			.map(modelKey);
		return {
			ok: false,
			error: `${key} unavailable this session (${status}${detail ? `: ${detail}` : ""}). No retry or fallback was sent. Alternatives: ${alternatives.length ? alternatives.join(", ") : "none in current scope"}.`,
		};
	}

	async function ask(args, ctx) {
		const parsed = typeof args === "string" ? parseArgs(args) : args;
		if (parsed.malformed) {
			ctx.ui.notify(`Advisor: ${parsed.malformed}.`, "error");
			return undefined;
		}
		if (!ctx.hasUI || typeof ctx.ui?.confirm !== "function" || typeof ctx.ui?.editor !== "function") {
			ctx.ui.notify(
				"Advisor external calls require interactive user consent. Run /advisor ask in TUI or RPC mode; nothing was sent.",
				"error",
			);
			return undefined;
		}
		if (ctx.signal?.aborted) {
			ctx.ui.notify("Advisor call cancelled; nothing was sent.", "info");
			return { ok: false, cancelled: true, error: "cancelled" };
		}
		let validation = validatePrompt(parsed.prompt);
		if (!validation.ok) {
			ctx.ui.notify(
				promptFailureMessage(validation, "Usage: /advisor ask [--model provider/model] <prompt>."),
				"error",
			);
			return undefined;
		}
		let prompt = validation.text;
		const found = candidates(ctx);
		if (found.error) {
			ctx.ui.notify(`Advisor ${found.error}`, "error");
			return undefined;
		}
		if (found.models.length === 0) {
			ctx.ui.notify("No advisor models available in current scope.", "warning");
			return undefined;
		}
		const resolved = await resolveModel(ctx, found.models, parsed.modelSpec);
		if (!resolved) return undefined;
		const model = resolved.model;
		if (ctx.signal?.aborted) {
			ctx.ui.notify("Advisor call cancelled; nothing was sent.", "info");
			return { ok: false, cancelled: true, error: "cancelled" };
		}
		let edited;
		try {
			edited = await ctx.ui.editor("Advisor prompt (review or edit; sent verbatim)", prompt);
		} catch {
			ctx.ui.notify("Advisor prompt editor failed; nothing was sent.", "error");
			return undefined;
		}
		if (ctx.signal?.aborted) {
			ctx.ui.notify("Advisor call cancelled; nothing was sent.", "info");
			return { ok: false, cancelled: true, error: "cancelled" };
		}
		if (edited === undefined) {
			ctx.ui.notify("Advisor prompt cancelled; nothing was sent.", "info");
			return undefined;
		}
		validation = validatePrompt(edited);
		if (!validation.ok) {
			if (validation.empty) {
				ctx.ui.notify("Advisor cancelled: empty prompt.", "info");
				return undefined;
			}
			ctx.ui.notify(
				promptFailureMessage(validation, "Advisor cancelled: empty prompt."),
				"error",
			);
			return undefined;
		}
		prompt = validation.text;
		if (ctx.signal?.aborted) {
			ctx.ui.notify("Advisor call cancelled; nothing was sent.", "info");
			return { ok: false, cancelled: true, error: "cancelled" };
		}
		let ok;
		try {
			ok = await ctx.ui.confirm(
				`Send advisor request to ${modelKey(model)}?`,
				payloadPreview(model, prompt),
			);
		} catch {
			ctx.ui.notify("Advisor confirmation failed; nothing was sent.", "error");
			return undefined;
		}
		if (!ok) {
			ctx.ui.notify("Advisor request cancelled; nothing was sent.", "info");
			return undefined;
		}
		if (ctx.signal?.aborted) {
			ctx.ui.notify("Advisor call cancelled; nothing was sent.", "info");
			return { ok: false, cancelled: true, error: "cancelled" };
		}
		if (resolved.pendingDefaultRevision !== undefined) {
			commitDefault(ctx, model, resolved.pendingDefaultRevision);
		}
		const outcome = await invoke(ctx, model, found.models, prompt, ctx.signal);
		if (outcome.ok) {
			ctx.ui.notify(`Advisor (${modelKey(model)}):\n\n${outcome.text}`, "info");
		} else if (outcome.cancelled) {
			ctx.ui.notify("Advisor call cancelled; no fallback request was sent.", "info");
		} else {
			ctx.ui.notify(`Advisor ${outcome.error}`, "error");
		}
		return outcome;
	}

	async function toolAsk(params, ctx, signal) {
		if (!ctx.hasUI || typeof ctx.ui?.confirm !== "function") {
			return {
				isError: true,
				error:
					"Advisor external calls require interactive user consent. Run /advisor ask in TUI or RPC mode; no request was sent.",
			};
		}
		const effectiveSignal = signal ?? ctx.signal;
		if (effectiveSignal?.aborted) return { isError: true, error: "Advisor call cancelled; nothing was sent." };
		const validation = validatePrompt(params?.prompt);
		if (!validation.ok) {
			return { isError: true, error: promptFailureMessage(validation, "Advisor prompt is required.") };
		}
		let prompt = validation.text;
		const found = candidates(ctx);
		if (found.error) return { isError: true, error: `Advisor ${found.error}` };
		if (found.models.length === 0) return { isError: true, error: "No advisor models available in current scope." };
		const override = typeof params?.model === "string" && params.model.trim() ? params.model.trim() : undefined;
		const model = override
			? found.models.find((m) => modelKey(m) === override)
			: state.defaultKey
				? found.models.find((m) => modelKey(m) === state.defaultKey && !state.unavailable.has(modelKey(m)))
				: undefined;
		if (!model) {
			return {
				isError: true,
				error: override
					? `Advisor model "${override}" is not available in current scope.`
					: "Advisor has no usable session default. Set one with /advisor set <provider/model>; nothing was sent.",
			};
		}
		if (effectiveSignal?.aborted) return { isError: true, error: "Advisor call cancelled; nothing was sent." };
		let ok;
		try {
			ok = await ctx.ui.confirm(
				`Allow model-initiated advisor request to ${modelKey(model)}?`,
				payloadPreview(model, prompt),
			);
		} catch {
			return { isError: true, error: "Advisor confirmation failed; nothing was sent." };
		}
		if (!ok) {
			return { isError: true, error: "Advisor request was not approved by the user; nothing was sent." };
		}
		if (effectiveSignal?.aborted) return { isError: true, error: "Advisor call cancelled; nothing was sent." };
		const recheck = validatePrompt(prompt);
		if (!recheck.ok) {
			return { isError: true, error: promptFailureMessage(recheck, "Advisor prompt is required.") };
		}
		prompt = recheck.text;
		const outcome = await invoke(ctx, model, found.models, prompt, effectiveSignal);
		if (!outcome.ok) {
			return { isError: true, error: outcome.cancelled ? "Advisor call cancelled." : `Advisor ${outcome.error}` };
		}
		return { text: outcome.text, usage: outcome.usage };
	}

	async function command(rawArgs, ctx) {
		const parsed = parseArgs(rawArgs);
		switch (parsed.action) {
			case "help":
				ctx.ui.notify(HELP_TEXT, "info");
				return;
			case "list":
				await list(ctx);
				return;
			case "clear":
				await clear(ctx);
				return;
			case "set":
				await setDefault(parsed.modelSpec, ctx);
				return;
			case "ask":
				await ask(parsed, ctx);
				return;
			default:
				ctx.ui.notify(HELP_TEXT, "info");
		}
	}

	return {
		SYSTEM_PROMPT,
		helpText: HELP_TEXT,
		state,
		restore,
		command,
		ask,
		toolAsk,
		parseArgs,
	};
}
