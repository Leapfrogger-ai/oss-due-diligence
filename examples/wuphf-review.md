# Worked Example: Reviewing `nex-crm/wuphf`

This is a complete record of a real review using this skill — the methodology applied end-to-end against a publicly available repository, with the prompts that drove it and the analysis that came back. It exists as a reference for what "running this skill" actually looks like, including how the depth of investigation grew across three rounds as the user's questions became more adversarial.

The repo under review was `https://github.com/nex-crm/wuphf` — described in its README as "Claude Codes collaborating, debating and gossiping to run your company autonomously." It's an agent-harness archetype (see `threat-models.md`), which means Phase 2's emphasis falls on credential surface, prompt-injection defenses, and supply-chain integrity.

## The arc of the review

The user asked three questions in sequence. Each one expanded the scope:

1. *"Can you do a deep tech and security review of this project, its contributors and find out whether it's safe to use?"* → Phase 1
2. *"Can you do proper red-teaming on this repo as well? Is there any phone-home, backdoor, sleeper-cell or some other code/config that can be remote, event triggered? What's the best way to work with such codebases so we can be sure we're not open to supply-chain injected attacks from upstream (esp. if we decide to fork off and build on it) as well as any dependencies this project relies on from other oss libs/repos etc.?"* → Phase 2 + Phase 3
3. *"Can you make a Claude skill out of this whole experience…"* → led to this skill

This is a typical adoption flow. The first question is "should I be open to this at all?" The second is "if I'm going to take this seriously, what am I actually exposed to?" The third is "if I'm going to live with this, how?" The skill exists because that arc is common enough to be worth encoding.

## Round 1 — Phase 1 due diligence

### What was checked

**Identity and provenance**:

- The org `nex-crm` had a GitHub Verified badge controlling the domain `nex.ai`.
- An independent search confirmed Nex.ai is a real, funded pre-seed AI-CRM startup (investors: Together Fund, BoldCap), with publicly identifiable founders (Najmuzzaman Mohammad, Husnain Javed).
- The human contributor `najmuzzaman-mohammad` lined up across LinkedIn, X, a YouTube founder interview, and a 9+ year GitHub history.
- The other contributor was the `claude` GitHub account (linked to `@anthropics`, 41k followers) — the canonical Anthropic Claude Code attribution, not a lookalike.

**License**: MIT, copyright "Nex CRM 2026" — clean, matches README claim.

**Stated purpose vs. actual code**: README described a small terminal app; actual repo was ~235k lines of Go with substantial structure (broker, channel UI, MCP server, image gen, calendar, scanner, multiple provider integrations). Investigated this discrepancy — the directory layout was internally coherent and the size was justified by the actual feature set. Not a flag, just worth noting.

**High-risk surfaces**:

- *Network endpoints*: enumerated all hardcoded URLs. All matched expected destinations: model APIs (Anthropic, OpenAI, Gemini, MuAPI, Higgsfield), package registries (npm), GitHub APIs, Telegram (optional bot), Composio, plus their own `app.nex.ai` (gated behind opt-in via `--no-nex` / `WUPHF_NO_NEX`).
- *Subprocess execution*: enumerated all `exec.Command` calls. All were known executables (`tmux`, `git`, `claude`/`codex`/`opencode`, OS-native `open`/`xdg-open`). Arguments were passed as discrete arrays, not concatenated into shell strings — no injection-shaped patterns.
- *Listeners*: the broker bound to `127.0.0.1` only, used bearer-token auth from `crypto/rand`, wrote the token file with `0600` permissions, had explicit DNS rebinding protection on the one unauthenticated localhost endpoint (validated both `RemoteAddr` and `Host` header).
- *Secret handling*: configured under `~/.wuphf/config.json`, with `WUPHF_*` and `NEX_*` env var overrides, restrictive permissions on token files.

**Code quality signals**:

- Pre-commit `secretlint` for credential leak detection.
- A test (`TestEveryProtectedRouteRequiresAuth`) that fails CI if any new HTTP route is added without auth middleware — defensive testing.
- Pinned action SHAs in workflows with `# ratchet:` comments tracking versions.
- `permissions: {}` defaults in workflow files.
- Conventional commit history with real PR review chains.

### Round 1 verdict

The Phase 1 verdict was: "Looks legitimate, and unusually security-conscious for an early-stage open-source project." The note "early-stage" mattered — `v0.1.0`, 14 commits visible on main, two contributors. A single bad commit at this scale is the entire risk; that's a different posture than a mature 5-year project.

The honest answer at this phase wasn't "it's safe," it was: "the contributors and code look like what they claim to be, the security hygiene is good, and the things you'd be worried about are the *category* (autonomous agents acting on your data) rather than something hidden in this specific implementation."

## Round 2 — Phase 2 red-team

The user's follow-up explicitly asked for adversarial assessment, plus operating posture. So Phase 2 + Phase 3 in one round.

### What was checked

**Phone-home / telemetry**: classified every outbound URL by category. No analytics SDKs (`segment`, `mixpanel`, `posthog`, `sentry`, `datadog`) found. The only first-party endpoint (`app.nex.ai`) was gated behind opt-in flags, and the gate was real — the Nex client code was isolated to a single package (`internal/nex/`) and verifiably skipped when disabled. No "anonymous usage" first-run pings.

**Time/event triggers (sleeper shapes)**:

- Searched all `time.Date(` usage in non-test code: 2 hits, both benign (cron-style scheduling helper, calendar-view week boundary). No future-dated `if`-gates.
- Catalogued all 102 environment variables read by the binary. The one that warranted close inspection — `WUPHF_UNSAFE` — turned out to be the *opposite* of a backdoor: it bypasses the human-approval gate on agent-initiated mutating actions. The code comment documenting it: "a prompt-injected agent cannot send email, write to a CRM, or post a Slack message without the human explicitly clicking approve." The author had articulated the right threat model for an agent harness, with the bypass being an explicit, documented escape hatch.
- No hostname-based branching, no network-condition-gated execution paths.

**Hidden execution paths**:

- All `init()` functions inspected. Every one was a registry-pattern factory call — small, deterministic, no I/O, no network, no goroutines.
- No `plugin.Open`, no `reflect.MakeFunc` into network paths, no `eval`-style dynamic-code patterns being fed user-supplied input.

**Reverse-shell / obfuscation patterns**:

- All `/dev/tcp/` matches were localhost port-readiness checks in shell scripts (`exec 3<>/dev/tcp/127.0.0.1/$port`).
- All `base64.*Decode` matches were in legitimate places: image storage, OpenClaw identity keys, JWT/JSON parsing.
- No suspicious TLDs in any hardcoded URL.

**Supply-chain footholds**:

- *npm postinstall*: read line by line. SHA256-verified download from this repo's own GitHub Releases, with an explicit comment articulating why integrity failures must be fatal: "silently continuing would allow a compromised release token to plant a backdoored binary on every machine that runs `npm install wuphf`." Network failures could be soft-failed via env var; integrity failures could not. This is the responsible version of the postinstall pattern.
- *Go dependencies*: all direct deps were mainstream, well-known libraries (charmbracelet/bubbletea for TUI, gorilla/websocket, jackc/pgx, modelcontextprotocol/go-sdk, modernc/sqlite, google.golang.org/genai). No typo-squat candidates, no obscure single-author micro-deps doing critical work.
- *Lockfile*: `go.sum` present (344 entries), enforced by Go's module system on every build.
- *Dependabot*: configured for both Go modules and GitHub Actions, weekly schedule.

**CI workflow patterns**:

- No `pull_request_target` (the dangerous trigger).
- One `workflow_run`, scoped to their own `Release` workflow's completion — safe pattern.
- Action versions pinned to full commit SHAs with a `ratchet-check` workflow enforcing it.
- Default `permissions: {}` with explicit per-job grants.
- The `/approve` PR-comment workflow validated the commenter was an org member.

### Round 2 verdict

The methodology came back clean across all six Phase 2 categories. The phrasing in the response mattered: rather than "looks safe," the verdict was "I traced these specific wires and here's what I found at each one." That's the form a Phase 2 verdict should take — specific enough that the user can re-run the checks themselves and verify, vague enough that it doesn't certify anything not actually verified.

The closing note acknowledged what *wasn't* verified: "trust is a moving target — the right posture isn't 'I read it once and it's fine forever,' it's [Phase 3 practices]." That handoff to Phase 3 is the natural shape of a complete review.

## Round 2 — Phase 3 operating posture

The Phase 3 advice given was tailored to this repo's archetype (agent harness) and the user's apparent context (considering forking and building on it). The structure was:

**Initial vetting**: pin to a specific SHA, build from source rather than installing the prebuilt binary, run it once under network instrumentation to verify the runtime endpoints match the source review.

**Sandboxing**: VM or container, scratch git checkout, scoped API keys per provider, separate test workspaces for Slack/Gmail/etc., never the only copy of any credential.

**Dependency drift**: `go mod verify` after fresh clones; `GOFLAGS=-mod=readonly` in CI; `govulncheck`, `osv-scanner`, or `trivy fs` on a schedule. For npm: `npm config set ignore-scripts true` and run their postinstall manually after reading.

**Build reproducibly and verify out-of-band**: own goreleaser pipeline on the fork, `cosign sign-blob` for releases.

**CI hygiene on the fork**: adopt the upstream patterns (pinned SHAs, empty default permissions, signed commits on protected branches, no `pull_request_target`).

**Operational containment for the running agents**: don't set `WUPHF_UNSAFE=1` casually; on shared hardware run the broker as a separate user.

**Watch upstream**: star/watch releases, skim every release diff before bumping the fork, treat the methodology as iterative — re-run Phase 1 + Phase 2 against each upstream sync diff.

The closing line was the operating principle: *"the right posture isn't 'I read it once and it's fine forever,' it's 'I rebuild from source, I diff every upgrade, I run it sandboxed, and I assume any agent harness is one credential leak away from being a problem.'"*

## What this example illustrates about the skill

A few things worth pulling out:

**The depth grew with the question, not by default.** The Phase 1 review didn't try to look like Phase 2 to seem thorough. The Phase 2 review didn't preempt Phase 3. Each phase was scoped to its question, and the handoff was explicit. This is the right pattern — over-thoroughness on the first round produces fatigue and obscures the actual signal.

**Specificity mattered more than reassurance.** "Here are 6 things I checked, here's what I found at each" is more useful than "looks safe." The user can verify the specific findings; they can't verify a vibe.

**Honest acknowledgment of what wasn't checked.** No review establishes that a binary will never do anything bad. The methodology surfaces evidence; the user weighs it. The right closing posture is "here's what I confirmed, here's what's still trust-based, here's how to keep checking" — not a certification.

**The archetype-specific concerns surfaced naturally.** Because wuphf is an agent harness, the prompt-injection defense (the approval gate, `WUPHF_UNSAFE`, the skill guard) became a focal point — and finding that the author had clearly thought about that threat was a strong positive signal that didn't translate to other archetypes. A different archetype would have shifted the review's center of gravity.

**The deliverable wasn't a yes/no.** It was a posture: try it sandboxed, with scoped keys, on a dev machine, and re-run the methodology on every upgrade. That's the form a useful answer takes when the user is choosing whether to bring a third-party tool into their work.
