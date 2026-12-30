import test from "node:test";
import assert from "node:assert/strict";
import {
	createAdvisor,
	detectSensitiveText,
	extractText,
	MAX_PROMPT_BYTES,
	MAX_PROMPT_CHARS,
	parseArgs,
	SYSTEM_PROMPT,
} from "./advisor-core.mjs";

function makeModel(provider, id) {
	return { provider, id, name: `${provider}/${id}`, type: "chat" };
}

function makeAssistant(text, extra = {}) {
	return {
		role: "assistant",
		content: [{ type: "text", text }],
		stopReason: "stop",
		usage: { input: 1, output: 1, cacheRead: 0, cacheWrite: 0, totalTokens: 2, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 } },
		...extra,
	};
}

function setup(overrides = {}) {
	const models = overrides.models ?? [makeModel("vendor", "model-a"), makeModel("vendor", "model-b")];
	const calls = [];
	const entries = [];
	const usage = [];
	const notices = [];
	const ui = {
		notify: (text, kind = "info") => notices.push({ text, kind }),
		select: overrides.select ?? (async () => "vendor/model-a"),
		confirm: overrides.confirm ?? (async () => true),
		editor: overrides.editor ?? (async (_title, prefill) => prefill),
	};
	const registry = {
		calls,
		getAvailable: () => models,
		hasConfiguredAuth: overrides.hasAuth ?? (() => true),
		complete: (model, context, options) => {
			calls.push({ model, context, options });
			if (overrides.complete) return overrides.complete(model, context, options);
			return Promise.resolve(makeAssistant("review text"));
		},
	};
	const ctx = {
		hasUI: overrides.hasUI ?? true,
		mode: "tui",
		signal: overrides.signal,
		scopedModels: overrides.scopedModels ?? [],
		registry,
		ui,
		sessionEntries: () => overrides.sessionEntries ?? entries,
		appendEntry: (type, data) => entries.push({ type: "custom", customType: type, data }),
		appendUsage: (record) => usage.push(record),
	};
	return { ctx, calls, entries, usage, notices, models };
}

test("parseArgs supports list/set/clear/ask and per-call --model", () => {
	assert.deepEqual(parseArgs("list"), { action: "list" });
	assert.deepEqual(parseArgs("set vendor/model-a"), { action: "set", modelSpec: "vendor/model-a" });
	assert.deepEqual(parseArgs("clear"), { action: "clear" });
	assert.deepEqual(parseArgs("ask why?"), { action: "ask", prompt: "why?", modelSpec: undefined });
	assert.deepEqual(parseArgs("ask --model vendor/model-b why?"), {
		action: "ask",
		prompt: "why?",
		modelSpec: "vendor/model-b",
	});
	assert.deepEqual(parseArgs("--model vendor/model-b why?"), {
		action: "ask",
		prompt: "why?",
		modelSpec: "vendor/model-b",
	});
	assert.equal(parseArgs("ask --model").malformed, "--model needs <provider/model>");
	assert.equal(parseArgs("--model=vendor/model-b why?").malformed, "--model= is not supported; use --model <provider/model>");
	assert.equal(parseArgs("ask --model=vendor/model-b why?").malformed, "--model= is not supported; use --model <provider/model>");
});

test("--model=... forms are rejected without calling editor, confirm, or provider", async () => {
	for (const args of ["--model=vendor/model-b question", "ask --model=vendor/model-b question"]) {
		let editorCalled = false;
		let confirmCalled = false;
		const s = setup({
			editor: async (_title, prefill) => {
				editorCalled = true;
				return prefill;
			},
			confirm: async () => {
				confirmCalled = true;
				return true;
			},
		});
		const advisor = createAdvisor();
		await advisor.command(args, s.ctx);
		assert.equal(s.calls.length, 0);
		assert.equal(editorCalled, false);
		assert.equal(confirmCalled, false);
		assert.ok(s.notices.some((n) => n.kind === "error" && /--model= is not supported/.test(n.text)));
	}
});

test("list only shows configured auth models and never calls complete", async () => {
	const { ctx, notices, calls } = setup({
		models: [makeModel("vendor", "ok"), makeModel("vendor", "noauth")],
		hasAuth: (model) => model.id === "ok",
	});
	const advisor = createAdvisor();
	await advisor.command("list", ctx);
	assert.equal(calls.length, 0);
	const text = notices.map((n) => n.text).join("\n");
	assert.match(text, /vendor\/ok/);
	assert.doesNotMatch(text, /vendor\/noauth/);
	assert.match(text, /not endpoint reachability/);
});

test("session default persists in branch entries and clear restores none", async () => {
	const first = setup();
	const advisor = createAdvisor();
	await advisor.command("set vendor/model-a", first.ctx);
	assert.equal(advisor.state.defaultKey, "vendor/model-a");
	const entries = first.entries;
	const second = setup({ sessionEntries: entries });
	const restored = createAdvisor();
	restored.restore(second.ctx);
	assert.equal(restored.state.defaultKey, "vendor/model-a");
	await restored.command("clear", second.ctx);
	const third = setup({ sessionEntries: second.entries });
	const cleared = createAdvisor();
	cleared.restore(third.ctx);
	assert.equal(cleared.state.defaultKey, null);
});

test("restore clears default and unavailable when branch has no advisor-default", () => {
	const advisor = createAdvisor();
	advisor.state.defaultKey = "vendor/model-a";
	advisor.state.unavailable.set("vendor/model-b", "provider error");
	const before = advisor.state.defaultRevision;
	advisor.restore(setup({ sessionEntries: [] }).ctx);
	assert.equal(advisor.state.defaultKey, null);
	assert.equal(advisor.state.unavailable.size, 0);
	assert.ok(advisor.state.defaultRevision > before);
});

test("restore replays branch default and clears stale unavailable marks", () => {
	const advisor = createAdvisor();
	advisor.state.defaultKey = "vendor/model-b";
	advisor.state.unavailable.set("vendor/model-a", "provider error");
	const entries = [{ type: "custom", customType: "advisor-default", data: { provider: "vendor", modelId: "model-a" } }];
	advisor.restore(setup({ sessionEntries: entries }).ctx);
	assert.equal(advisor.state.defaultKey, "vendor/model-a");
	assert.equal(advisor.state.unavailable.size, 0);
});

test("session_start and session_tree branch switches restore the active branch default", () => {
	const branchA = [{ type: "custom", customType: "advisor-default", data: { provider: "vendor", modelId: "model-b" } }];
	const branchB = [
		{ type: "custom", customType: "advisor-default", data: { provider: "vendor", modelId: "model-b" } },
		{ type: "custom", customType: "advisor-default", data: { provider: "vendor", modelId: "model-a" } },
	];
	const advisor = createAdvisor();
	advisor.restore(setup({ sessionEntries: branchA }).ctx);
	assert.equal(advisor.state.defaultKey, "vendor/model-b");
	advisor.restore(setup({ sessionEntries: [] }).ctx);
	assert.equal(advisor.state.defaultKey, null);
	advisor.restore(setup({ sessionEntries: branchB }).ctx);
	assert.equal(advisor.state.defaultKey, "vendor/model-a");
});

test("in-flight selection cannot restore default after branch restore or clear", async () => {
	const resolvers = [];
	const s = setup({
		select: () => new Promise((resolve) => resolvers.push(resolve)),
		confirm: async () => true,
	});
	const advisor = createAdvisor();
	const pending = advisor.ask("question", s.ctx);
	await waitUntil(() => resolvers.length === 1);
	advisor.restore(setup({ sessionEntries: [{ type: "custom", customType: "advisor-default", data: { provider: "vendor", modelId: "model-b" } }] }).ctx);
	resolvers[0]("vendor/model-a");
	const outcome = await pending;
	assert.equal(outcome.ok, true);
	assert.equal(advisor.state.defaultKey, "vendor/model-b");
	assert.equal(s.entries.filter((e) => e.customType === "advisor-default").length, 0);

	const resolvers2 = [];
	const s2 = setup({
		select: () => new Promise((resolve) => resolvers2.push(resolve)),
		confirm: async () => true,
	});
	const advisor2 = createAdvisor();
	const pending2 = advisor2.ask("question", s2.ctx);
	await waitUntil(() => resolvers2.length === 1);
	await advisor2.command("clear", s2.ctx);
	const defaultEntriesAfterClear = s2.entries.filter((e) => e.customType === "advisor-default").length;
	resolvers2[0]("vendor/model-a");
	const outcome2 = await pending2;
	assert.equal(outcome2.ok, true);
	assert.equal(advisor2.state.defaultKey, null);
	assert.equal(s2.entries.filter((e) => e.customType === "advisor-default").length, defaultEntriesAfterClear);
});

test("per-call override preserves the session default and consent shows exact payload", async () => {
	const { ctx, calls, notices } = setup();
	const advisor = createAdvisor();
	await advisor.command("set vendor/model-a", ctx);
	const originalConfirm = ctx.ui.confirm;
	let confirmTitle = "";
	let confirmBody = "";
	ctx.ui.confirm = async (title, body) => {
		confirmTitle = title;
		confirmBody = body;
		return originalConfirm(title, body);
	};
	await advisor.command("ask --model vendor/model-b Question?", ctx);
	assert.equal(advisor.state.defaultKey, "vendor/model-a");
	assert.equal(calls.length, 1);
	assert.equal(calls[0].model.id, "model-b");
	assert.equal(confirmTitle, "Send advisor request to vendor/model-b?");
	assert.match(confirmBody, /Destination: vendor\/model-b/);
	assert.match(confirmBody, new RegExp(SYSTEM_PROMPT.slice(0, 20)));
	assert.match(confirmBody, /Question\?/);
	const sent = calls[0].context.messages[0].content[0].text;
	assert.equal(sent, "Question?");
	assert.equal(calls[0].context.systemPrompt, SYSTEM_PROMPT);
	assert.ok(notices.some((n) => /review text/.test(n.text)));
});

test("editor edits exact outbound prompt before confirmation", async () => {
	const { ctx, calls } = setup({
		editor: async (_title, prefill) => `${prefill} (minimized)`,
	});
	const advisor = createAdvisor();
	await advisor.command("ask original", ctx);
	assert.equal(calls.length, 1);
	assert.equal(calls[0].context.messages[0].content[0].text, "original (minimized)");
});

test("confirm refusal and editor cancel make no external call", async () => {
	const refused = setup({ confirm: async () => false });
	const advisor1 = createAdvisor();
	await advisor1.command("ask question", refused.ctx);
	assert.equal(refused.calls.length, 0);
	assert.ok(refused.notices.some((n) => /nothing was sent/.test(n.text)));

	const edited = setup({ editor: async () => undefined });
	const advisor2 = createAdvisor();
	await advisor2.command("ask question", edited.ctx);
	assert.equal(edited.calls.length, 0);
});

test("headless command and tool fail closed with actionable error", async () => {
	const headless = setup({ hasUI: false });
	const advisor = createAdvisor();
	await advisor.command("ask question", headless.ctx);
	assert.equal(headless.calls.length, 0);
	assert.ok(headless.notices.some((n) => n.kind === "error" && /interactive user consent/.test(n.text)));

	const toolOutcome = await advisor.toolAsk({ prompt: "question" }, headless.ctx, undefined);
	assert.equal(toolOutcome.isError, true);
	assert.match(toolOutcome.error, /interactive user consent/);
	assert.equal(headless.calls.length, 0);
});

test("model-initiated tool requires UI confirmation and session default", async () => {
	const advisory = setup({ confirm: async () => true });
	const advisor = createAdvisor();
	const noDefault = await advisor.toolAsk({ prompt: "question" }, advisory.ctx);
	assert.equal(noDefault.isError, true);
	assert.equal(advisory.calls.length, 0);

	await advisor.command("set vendor/model-a", advisory.ctx);
	const result = await advisor.toolAsk({ prompt: "question" }, advisory.ctx);
	assert.equal(result.text, "review text");
	assert.equal(advisory.calls.length, 1);
	assert.equal(advisory.calls[0].model.id, "model-a");

	const deniedAdvisor = createAdvisor();
	const denied = setup({ confirm: async () => false });
	await deniedAdvisor.command("set vendor/model-a", denied.ctx);
	const deniedResult = await deniedAdvisor.toolAsk({ prompt: "question" }, denied.ctx);
	assert.equal(deniedResult.isError, true);
	assert.equal(denied.calls.length, 0);
});

test("provider error marks model unavailable, lists alternatives, and does not retry", async () => {
	const { ctx, calls, notices } = setup({
		complete: async () => makeAssistant("", { stopReason: "error", errorMessage: "connection refused" }),
	});
	const advisor = createAdvisor();
	await advisor.command("ask question", ctx);
	assert.equal(calls.length, 1);
	assert.equal(advisor.state.unavailable.get("vendor/model-a"), "provider error");
	assert.ok(notices.some((n) => n.kind === "error" && /vendor\/model-b/.test(n.text) && /No retry or fallback/.test(n.text)));
	assert.equal(JSON.stringify(notices).includes("connection refused"), false);
});

test("timeout aborts the call and marks unavailable without retry", async () => {
	let aborted = false;
	const { ctx, calls } = setup({
		complete: (_model, _context, options) =>
			new Promise((_resolve, reject) => {
				options.signal.addEventListener("abort", () => {
					aborted = true;
					reject(new Error("aborted"));
				});
			}),
	});
	const advisor = createAdvisor({ timeoutMs: 20 });
	await advisor.command("ask question", ctx);
	assert.equal(calls.length, 1);
	assert.equal(aborted, true);
	assert.match(advisor.state.unavailable.get("vendor/model-a"), /timed out|timeout/i);
});

test("sensitive-pattern prompt is refused before consent or call", async () => {
	let confirmCalled = false;
	const { ctx, calls } = setup({
		confirm: async () => {
			confirmCalled = true;
			return true;
		},
	});
	const advisor = createAdvisor();
	await advisor.command("ask API_KEY=supersecret123", ctx);
	assert.equal(detectSensitiveText("API_KEY=supersecret123"), "credential assignment");
	assert.equal(confirmCalled, false);
	assert.equal(calls.length, 0);
});

test("extractText only reads text blocks", () => {
	assert.equal(
		extractText({ content: [{ type: "thinking", thinking: "x" }, { type: "text", text: "a" }, { type: "text", text: "b" }] }),
		"a\nb",
	);
});

function makeTrackedSignal() {
	const controller = new AbortController();
	let listenerCount = 0;
	return {
		get aborted() {
			return controller.signal.aborted;
		},
		addEventListener(type, fn, opts) {
			listenerCount += 1;
			controller.signal.addEventListener(type, fn, opts);
		},
		removeEventListener(type, fn) {
			listenerCount -= 1;
			controller.signal.removeEventListener(type, fn);
		},
		abort() {
			controller.abort();
		},
		get listenerCount() {
			return listenerCount;
		},
	};
}

async function waitUntil(predicate, timeoutMs = 500) {
	const started = Date.now();
	while (!predicate()) {
		if (Date.now() - started > timeoutMs) throw new Error("waitUntil timeout");
		await new Promise((resolve) => setTimeout(resolve, 1));
	}
}

test("interactive selection commits default only after valid selection and consent", async () => {
	const valid = setup({ select: async () => "vendor/model-a", confirm: async () => true });
	const advisor = createAdvisor();
	await advisor.ask("question", valid.ctx);
	assert.equal(advisor.state.defaultKey, "vendor/model-a");
	assert.equal(valid.calls.length, 1);
	assert.equal(valid.entries.filter((e) => e.customType === "advisor-default").length, 1);

	const invalid = setup({ select: async () => "vendor/not-listed" });
	const a2 = createAdvisor();
	await a2.ask("question", invalid.ctx);
	assert.equal(a2.state.defaultKey, null);
	assert.equal(invalid.calls.length, 0);
	assert.equal(invalid.entries.length, 0);

	const declined = setup({ select: async () => "vendor/model-a", confirm: async () => false });
	const a3 = createAdvisor();
	await a3.ask("question", declined.ctx);
	assert.equal(a3.state.defaultKey, null);
	assert.equal(declined.calls.length, 0);
	assert.equal(declined.entries.length, 0);

	const cancelledEdit = setup({ select: async () => "vendor/model-a", editor: async () => undefined });
	const a4 = createAdvisor();
	await a4.ask("question", cancelledEdit.ctx);
	assert.equal(a4.state.defaultKey, null);
	assert.equal(cancelledEdit.calls.length, 0);
	assert.equal(cancelledEdit.entries.length, 0);
});

test("concurrent first selections do not overwrite a newer committed default", async () => {
	const selectResolvers = [];
	const { ctx, calls, entries } = setup({
		select: () => new Promise((resolve) => selectResolvers.push(resolve)),
		confirm: async () => true,
	});
	const advisor = createAdvisor();
	const first = advisor.ask("one", ctx);
	const second = advisor.ask("two", ctx);
	await waitUntil(() => selectResolvers.length === 2);
	selectResolvers[0]("vendor/model-a");
	await first;
	assert.equal(advisor.state.defaultKey, "vendor/model-a");
	selectResolvers[1]("vendor/model-b");
	await second;
	assert.equal(advisor.state.defaultKey, "vendor/model-a");
	assert.deepEqual(calls.map((call) => call.model.id), ["model-a", "model-b"]);
	assert.equal(entries.filter((e) => e.customType === "advisor-default").length, 1);
});

test("pre-aborted signal sends nothing and mutates no state", async () => {
	const controller = new AbortController();
	controller.abort();
	const s = setup({
		signal: controller.signal,
		editor: async () => {
			throw new Error("editor should not run");
		},
		confirm: async () => {
			throw new Error("confirm should not run");
		},
	});
	const advisor = createAdvisor();
	const outcome = await advisor.ask("question", s.ctx);
	assert.equal(outcome.cancelled, true);
	assert.equal(s.calls.length, 0);
	assert.equal(s.entries.length, 0);
	assert.equal(advisor.state.defaultKey, null);

	const t = setup();
	const a2 = createAdvisor();
	const toolOutcome = await a2.toolAsk({ prompt: "question", model: "vendor/model-a" }, t.ctx, controller.signal);
	assert.equal(toolOutcome.isError, true);
	assert.equal(t.calls.length, 0);
	assert.equal(t.entries.length, 0);
});

test("abort during editor or immediately after consent prevents call and default commit", async () => {
	const c1 = new AbortController();
	const s1 = setup({
		signal: c1.signal,
		editor: async (_title, prefill) => {
			c1.abort();
			return prefill;
		},
	});
	const a1 = createAdvisor();
	const o1 = await a1.ask("question", s1.ctx);
	assert.equal(o1.cancelled, true);
	assert.equal(s1.calls.length, 0);
	assert.equal(s1.entries.length, 0);
	assert.equal(a1.state.defaultKey, null);

	const c2 = new AbortController();
	const s2 = setup({
		signal: c2.signal,
		select: async () => "vendor/model-a",
		confirm: async () => {
			c2.abort();
			return true;
		},
	});
	const a2 = createAdvisor();
	const o2 = await a2.ask("question", s2.ctx);
	assert.equal(o2.cancelled, true);
	assert.equal(s2.calls.length, 0);
	assert.equal(s2.entries.length, 0);
	assert.equal(a2.state.defaultKey, null);

	const c3 = new AbortController();
	const s3 = setup({
		signal: c3.signal,
		select: async () => "vendor/model-a",
		confirm: async () => {
			queueMicrotask(() => c3.abort());
			return true;
		},
	});
	const a3 = createAdvisor();
	const o3 = await a3.ask("question", s3.ctx);
	assert.equal(o3.cancelled, true);
	assert.equal(s3.calls.length, 0);
	assert.equal(s3.entries.length, 0);
	assert.equal(a3.state.defaultKey, null);
});

test("timeout resolves promptly when provider ignores abort and cleans listener", async () => {
	let aborted = false;
	const tracked = makeTrackedSignal();
	const s = setup({
		signal: tracked,
		complete: (_model, _context, options) =>
			new Promise(() => {
				options.signal.addEventListener("abort", () => {
					aborted = true;
				});
			}),
	});
	const advisor = createAdvisor({ timeoutMs: 20 });
	const started = Date.now();
	const outcome = await advisor.ask("question", s.ctx);
	assert.equal(outcome.ok, false);
	assert.match(advisor.state.unavailable.get("vendor/model-a"), /request timed out/);
	assert.equal(aborted, true);
	assert.ok(Date.now() - started < 500);
	assert.equal(tracked.listenerCount, 0);
});

test("late provider resolution and rejection after timeout are ignored without unhandled rejection", async () => {
	const unhandled = [];
	const onUnhandled = (reason) => unhandled.push(reason);
	process.on("unhandledRejection", onUnhandled);
	try {
		const rejecting = setup({
			complete: () =>
				new Promise((_resolve, reject) => {
					setTimeout(() => reject(new Error("late boom")), 30);
				}),
		});
		const a1 = createAdvisor({ timeoutMs: 10 });
		const outcome1 = await a1.ask("question", rejecting.ctx);
		assert.equal(outcome1.ok, false);
		assert.equal(rejecting.calls.length, 1);
		assert.equal(a1.state.unavailable.get("vendor/model-a"), "request timed out");

		const resolving = setup({
			complete: () =>
				new Promise((resolve) => {
					setTimeout(() => resolve(makeAssistant("late text")), 30);
				}),
		});
		const a2 = createAdvisor({ timeoutMs: 10 });
		const outcome2 = await a2.ask("question", resolving.ctx);
		assert.equal(outcome2.ok, false);
		await new Promise((resolve) => setTimeout(resolve, 60));
		assert.equal(unhandled.length, 0);
		assert.equal(resolving.notices.some((n) => /late text/.test(n.text)), false);
		assert.equal(resolving.usage.length, 0);
		assert.equal(a2.state.unavailable.get("vendor/model-a"), "request timed out");
	} finally {
		process.off("unhandledRejection", onUnhandled);
	}
});

test("outer abort resolves cancelled promptly when provider ignores abort", async () => {
	const controller = new AbortController();
	let aborted = false;
	const s = setup({
		signal: controller.signal,
		complete: (_model, _context, options) => {
			options.signal.addEventListener("abort", () => {
				aborted = true;
			});
			return new Promise(() => {});
		},
	});
	const advisor = createAdvisor({ timeoutMs: 1000 });
	const pending = advisor.ask("question", s.ctx);
	setTimeout(() => controller.abort(), 10);
	const outcome = await pending;
	assert.equal(outcome.cancelled, true);
	assert.equal(aborted, true);
	assert.equal(s.calls.length, 1);
	assert.equal(s.usage.length, 0);
	assert.equal(advisor.state.unavailable.has("vendor/model-a"), false);
});

test("bounded payload is rejected before preview/call and rechecked after edit", async () => {
	let editorCalled = false;
	let confirmCalled = false;
	const s = setup({
		editor: async (_title, prefill) => {
			editorCalled = true;
			return prefill;
		},
		confirm: async () => {
			confirmCalled = true;
			return true;
		},
	});
	const advisor = createAdvisor();
	const tooLong = await advisor.ask("x".repeat(MAX_PROMPT_CHARS + 1), s.ctx);
	assert.equal(tooLong, undefined);
	assert.equal(editorCalled, false);
	assert.equal(confirmCalled, false);
	assert.equal(s.calls.length, 0);
	assert.ok(s.notices.some((n) => n.kind === "error" && /rejected/i.test(n.text)));

	const multiByte = "你".repeat(6000);
	assert.ok(multiByte.length <= MAX_PROMPT_CHARS);
	assert.ok(new TextEncoder().encode(multiByte).length > MAX_PROMPT_BYTES);
	const sBytes = setup();
	const aBytes = createAdvisor();
	await aBytes.ask(multiByte, sBytes.ctx);
	assert.equal(sBytes.calls.length, 0);
	assert.ok(sBytes.notices.some((n) => /UTF-8 bytes/.test(n.text)));

	let editConfirmCalled = false;
	const sEdit = setup({
		editor: async () => "y".repeat(MAX_PROMPT_CHARS + 1),
		confirm: async () => {
			editConfirmCalled = true;
			return true;
		},
	});
	const aEdit = createAdvisor();
	await aEdit.ask("short", sEdit.ctx);
	assert.equal(editConfirmCalled, false);
	assert.equal(sEdit.calls.length, 0);

	const sSecretEdit = setup({ editor: async () => "API_KEY=supersecret123" });
	const aSecret = createAdvisor();
	await aSecret.ask("short", sSecretEdit.ctx);
	assert.equal(sSecretEdit.calls.length, 0);
	assert.ok(sSecretEdit.notices.some((n) => /refused/i.test(n.text)));

	const sExact = setup();
	const aExact = createAdvisor();
	await aExact.ask("x".repeat(MAX_PROMPT_CHARS), sExact.ctx);
	assert.equal(sExact.calls.length, 1);

	let toolConfirmCalled = false;
	const sTool = setup({
		confirm: async () => {
			toolConfirmCalled = true;
			return true;
		},
	});
	const aTool = createAdvisor();
	const longTool = await aTool.toolAsk({ prompt: "z".repeat(MAX_PROMPT_CHARS + 1) }, sTool.ctx);
	assert.equal(longTool.isError, true);
	assert.match(longTool.error, /rejected/i);
	assert.equal(sTool.calls.length, 0);
	assert.equal(toolConfirmCalled, false);
	const secretTool = await aTool.toolAsk({ prompt: "API_KEY=supersecret123" }, sTool.ctx);
	assert.equal(secretTool.isError, true);
	assert.match(secretTool.error, /refused/i);
	assert.equal(sTool.calls.length, 0);
});

test("confirm throwing fails closed and sends nothing", async () => {
	const s = setup({
		select: async () => "vendor/model-a",
		confirm: async () => {
			throw new Error("ui gone");
		},
	});
	const advisor = createAdvisor();
	await advisor.ask("question", s.ctx);
	assert.equal(s.calls.length, 0);
	assert.equal(advisor.state.defaultKey, null);
	assert.equal(s.entries.length, 0);
	assert.ok(s.notices.some((n) => n.kind === "error" && /nothing was sent/.test(n.text)));

	const s2 = setup({
		confirm: async () => {
			throw new Error("ui gone");
		},
	});
	const a2 = createAdvisor();
	const out = await a2.toolAsk({ prompt: "question", model: "vendor/model-a" }, s2.ctx);
	assert.equal(out.isError, true);
	assert.equal(s2.calls.length, 0);
});

test("provider errors expose only generic categories and never leak secrets, URLs, data, or prompt", async () => {
	const secrets = [
		"api_key=lowercase-secret",
		"https://user:pass@example.test/private",
		"hf_abcdefghijklmnopqrstuvwxyz123456",
		"unknown-credential-XYZ987654",
	];
	const prompt = "review this private prompt";
	const leaky = secrets.join(" ");
	const s1 = setup({
		complete: async () => makeAssistant("", { stopReason: "error", errorMessage: `provider failed ${leaky} ${prompt}` }),
	});
	const a1 = createAdvisor();
	await a1.ask(prompt, s1.ctx);
	const blob1 = JSON.stringify(s1.notices) + JSON.stringify(s1.entries) + String(a1.state.unavailable.get("vendor/model-a"));
	assert.equal(a1.state.unavailable.get("vendor/model-a"), "provider error");
	for (const value of [...secrets, prompt]) {
		assert.equal(blob1.includes(value), false);
	}

	const s2 = setup({
		confirm: async () => true,
		complete: async () => {
			throw new Error(`network failed ${leaky} ${prompt}`);
		},
	});
	const a2 = createAdvisor();
	await a2.command("set vendor/model-a", s2.ctx);
	const out = await a2.toolAsk({ prompt }, s2.ctx);
	assert.equal(out.isError, true);
	assert.match(out.error, /provider error/);
	const blob2 =
		JSON.stringify(s2.notices) +
		JSON.stringify(s2.entries) +
		String(a2.state.unavailable.get("vendor/model-a")) +
		String(out.error);
	for (const value of [...secrets, prompt]) {
		assert.equal(blob2.includes(value), false);
	}

	const s3 = setup({
		models: [{ ...makeModel("vendor", "model-a"), baseUrl: "https://user:baseurlpass@example.test/v1" }],
		complete: async () =>
			makeAssistant("", {
				stopReason: "error",
				errorMessage: "https://user:baseurlpass@example.test/v1 data-secret",
			}),
	});
	const a3 = createAdvisor();
	await a3.ask(prompt, s3.ctx);
	const blob3 = JSON.stringify(s3.notices) + JSON.stringify(s3.entries) + String(a3.state.unavailable.get("vendor/model-a"));
	assert.equal(blob3.includes("baseurlpass"), false);
	assert.equal(blob3.includes("data-secret"), false);
});

test("registry listing errors are generic and do not leak raw error text", async () => {
	const s = setup();
	s.ctx.registry.getAvailable = () => {
		throw new Error("api_key=registry-secret https://user:pass@host");
	};
	const advisor = createAdvisor();
	await advisor.command("list", s.ctx);
	const blob = JSON.stringify(s.notices);
	assert.equal(blob.includes("registry-secret"), false);
	assert.equal(blob.includes("user:pass"), false);
	assert.match(blob, /could not list models/);
});

test("successful model output is returned verbatim without blanket redaction", async () => {
	const modelText = "Review: api_key=example Bearer abcdefghijklmnopqrstuvwx https://user:pass@example.test";
	const s = setup({ complete: async () => makeAssistant(modelText) });
	const advisor = createAdvisor();
	const out = await advisor.ask("question", s.ctx);
	assert.equal(out.ok, true);
	assert.equal(out.text, modelText);
	assert.ok(s.notices.some((n) => n.text.includes(modelText)));
	assert.equal(JSON.stringify(s.notices).includes("[redacted]"), false);
});

test("prompt detector documents best-effort limits", async () => {
	const advisor = createAdvisor();
	assert.match(advisor.helpText, /best-effort/);
	assert.match(advisor.helpText, /cannot detect arbitrary/);
	const s = setup();
	await advisor.ask("API_KEY=supersecret123", s.ctx);
	assert.ok(s.notices.some((n) => /best-effort/.test(n.text) && /cannot detect arbitrary/.test(n.text)));
});

test("--yes token is rejected without bypassing interactive consent", async () => {
	assert.match(parseArgs("--yes question").malformed, /--yes is not supported/);
	assert.match(parseArgs("ask --yes --model vendor/model-a q").malformed, /--yes is not supported/);
	let editorCalled = false;
	let confirmCalled = false;
	const s = setup({
		editor: async () => {
			editorCalled = true;
			return "x";
		},
		confirm: async () => {
			confirmCalled = true;
			return true;
		},
	});
	const advisor = createAdvisor();
	await advisor.command("--yes question", s.ctx);
	assert.equal(s.calls.length, 0);
	assert.equal(editorCalled, false);
	assert.equal(confirmCalled, false);
	assert.ok(s.notices.some((n) => /--yes is not supported/.test(n.text)));
});

test("tool override preserves session default", async () => {
	const s = setup({ confirm: async () => true });
	const advisor = createAdvisor();
	await advisor.command("set vendor/model-a", s.ctx);
	const result = await advisor.toolAsk({ prompt: "question", model: "vendor/model-b" }, s.ctx);
	assert.equal(result.text, "review text");
	assert.equal(advisor.state.defaultKey, "vendor/model-a");
	assert.equal(s.calls.at(-1).model.id, "model-b");
});

test("confirmation payload shows the exact edited outbound prompt without truncation or rewriting", async () => {
	const editedPrompt = "Line one --model=literal\nBearer not-a-token\nQ: review?";
	let seenTitle;
	let seenBody;
	const s = setup({
		editor: async () => editedPrompt,
		confirm: async (title, body) => {
			seenTitle = title;
			seenBody = body;
			return true;
		},
	});
	const advisor = createAdvisor();
	await advisor.command("ask initial", s.ctx);
	const expected = [
		"Destination: vendor/model-a",
		"",
		"System prompt:",
		SYSTEM_PROMPT,
		"",
		"User prompt (exact text sent):",
		editedPrompt,
	].join("\n");
	assert.equal(seenTitle, "Send advisor request to vendor/model-a?");
	assert.equal(seenBody, expected);
	assert.equal(s.calls[0].context.messages[0].content[0].text, editedPrompt);
});

test("tool confirmation payload matches the exact outbound prompt", async () => {
	const prompt = "exact prompt\nwith api_key=example and trailing?";
	let seenBody;
	const s = setup({
		confirm: async (_title, body) => {
			seenBody = body;
			return true;
		},
	});
	const advisor = createAdvisor();
	await advisor.command("set vendor/model-a", s.ctx);
	await advisor.toolAsk({ prompt }, s.ctx);
	const expected = [
		"Destination: vendor/model-a",
		"",
		"System prompt:",
		SYSTEM_PROMPT,
		"",
		"User prompt (exact text sent):",
		prompt,
	].join("\n");
	assert.equal(seenBody, expected);
	assert.equal(s.calls.at(-1).context.messages[0].content[0].text, prompt);
});

test("stability: repeated sessions clean listeners and keep state isolated", async () => {
	for (let i = 0; i < 20; i += 1) {
		const tracked = makeTrackedSignal();
		const s = setup({
			signal: tracked,
			select: async () => "vendor/model-a",
			confirm: async () => true,
		});
		const advisor = createAdvisor({ timeoutMs: 100 });
		await advisor.ask("question", s.ctx);
		assert.equal(tracked.listenerCount, 0);
		assert.equal(advisor.state.defaultKey, "vendor/model-a");
		assert.equal(s.calls.length, 1);
	}
	const first = createAdvisor();
	const second = createAdvisor();
	assert.equal(first.state.defaultKey, null);
	assert.equal(second.state.defaultKey, null);
});
