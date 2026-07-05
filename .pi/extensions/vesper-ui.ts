import type { AssistantMessage } from "@mariozechner/pi-ai";
import type { ExtensionAPI, Theme } from "@mariozechner/pi-coding-agent";
import { VERSION } from "@mariozechner/pi-coding-agent";
import { truncateToWidth, visibleWidth } from "@mariozechner/pi-tui";

function padToWidth(text: string, width: number): string {
	return text + " ".repeat(Math.max(0, width - visibleWidth(text)));
}

function boxedLine(theme: Theme, text: string, width: number, fg: Parameters<Theme["fg"]>[0] = "muted"): string {
	const line = truncateToWidth(text, width);
	return theme.bg("customMessageBg", theme.fg(fg, padToWidth(line, width)));
}

function formatTokens(count: number): string {
	if (count < 1000) return `${count}`;
	if (count < 10000) return `${(count / 1000).toFixed(1)}k`;
	if (count < 1000000) return `${Math.round(count / 1000)}k`;
	return `${(count / 1000000).toFixed(1)}M`;
}

export default function (pi: ExtensionAPI) {
	pi.on("session_start", async (_event, ctx) => {
		if (!ctx.hasUI) return;

		ctx.ui.setHeader((_tui, theme) => ({
			invalidate() {},
			render(width: number): string[] {
				const title = ` π  pi agent v${VERSION}`;
				const hints = " /settings theme/model • /hotkeys shortcuts • Ctrl+L model • Shift+Tab thinking • Ctrl+C twice quit";
				return [
					boxedLine(theme, title, width, "accent"),
					boxedLine(theme, hints, width, "muted"),
					"",
				];
			},
		}));

		ctx.ui.setFooter((_tui, theme, footerData) => {
			const unsubscribe = footerData.onBranchChange(() => _tui.requestRender());

			return {
				dispose: unsubscribe,
				invalidate() {},
				render(width: number): string[] {
					let input = 0;
					let output = 0;
					let cacheRead = 0;
					let cacheWrite = 0;
					let cost = 0;

					for (const entry of ctx.sessionManager.getEntries()) {
						if (entry.type === "message" && entry.message.role === "assistant") {
							const message = entry.message as AssistantMessage;
							input += message.usage.input;
							output += message.usage.output;
							cacheRead += message.usage.cacheRead;
							cacheWrite += message.usage.cacheWrite;
							cost += message.usage.cost.total;
						}
					}

					let cwd = ctx.sessionManager.getCwd();
					const home = process.env.HOME;
					if (home && cwd.startsWith(home)) cwd = `~${cwd.slice(home.length)}`;
					const branch = footerData.getGitBranch();
					if (branch) cwd += ` (${branch})`;
					const sessionName = pi.getSessionName();
					if (sessionName) cwd += ` • ${sessionName}`;

					const usage = ctx.getContextUsage();
					const context = usage ? `${usage.percent?.toFixed(1) ?? "?"}%/${formatTokens(usage.contextWindow)}` : "context ?";
					const stats = [
						input ? `↑${formatTokens(input)}` : undefined,
						output ? `↓${formatTokens(output)}` : undefined,
						cacheRead ? `R${formatTokens(cacheRead)}` : undefined,
						cacheWrite ? `W${formatTokens(cacheWrite)}` : undefined,
						cost ? `$${cost.toFixed(3)}` : undefined,
						context,
					].filter(Boolean).join("  ");

					const model = ctx.model ? `${ctx.model.provider}/${ctx.model.id}` : "no model";
					const right = truncateToWidth(model, Math.max(10, Math.floor(width * 0.55)));
					const left = truncateToWidth(stats || "ready", Math.max(0, width - visibleWidth(right) - 2));
					const gap = " ".repeat(Math.max(2, width - visibleWidth(left) - visibleWidth(right)));

					return [
						boxedLine(theme, cwd, width, "muted"),
						boxedLine(theme, `${left}${gap}${right}`, width, "dim"),
					];
				},
			};
		});
	});

	pi.registerCommand("vesper-ui-off", {
		description: "Restore pi's built-in header and footer",
		handler: async (_args, ctx) => {
			ctx.ui.setHeader(undefined);
			ctx.ui.setFooter(undefined);
			ctx.ui.notify("Vesper UI disabled", "info");
		},
	});
}
