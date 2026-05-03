# Threat Models by Project Type

The methodology in Phases 1–3 is general. The *emphasis* shifts depending on what kind of thing the repo is. A CLI tool that runs on your laptop, a library you link into your code, and a service you deploy to production all have different attack surfaces — and so the same review effort should be allocated differently.

This reference is a quick lookup of which checks matter most for which archetype. Use it to weight your effort, not to skip checks entirely.

## CLI tool that runs on your machine

**Examples**: a code formatter, an LLM client, a deployment helper, a build tool.

**Primary risks**:

- Postinstall scripts (if distributed via npm, pip, gem, etc.)
- The binary itself doing something other than its stated job
- Credential exfil (it has access to your shell env, your `~/.aws`, your `~/.ssh`, your git config, your browser cookies)
- Persistent foothold (writes to `~/.bashrc`, installs a launchd / systemd unit, modifies `PATH`)

**Where to focus**:

- Phase 1: scope mismatch (README says "small utility" but the binary is 200MB), exec patterns
- Phase 2: postinstall, env-gated behavior, what files it writes outside its working directory
- Phase 3: per-tool sandboxing isn't crazy for new tools — separate user account, container, or `firejail` on Linux

**De-emphasize**: HTTP server checks (probably no listener), pull_request_target (you're not running their CI). The supply-chain checks still matter — possibly more, since CLI tools are often distributed through ecosystems with weak provenance.

## Library you import into your code

**Examples**: a JSON parser, an HTTP client, a crypto library, a date utility.

**Primary risks**:

- Code runs in your process with your privileges. There's no sandboxing once you import.
- Transitive dependency creep — a library can pull in dozens of others.
- Maintainer compromise: the upstream account gets phished, a malicious update ships, your `npm install` pulls it in.
- Misuse-of-API bugs that turn into your CVEs.

**Where to focus**:

- Phase 1: maintainer identity, commit history, release cadence and discipline.
- Phase 2: dependency tree (this is where most of the surface lives), build-time hooks (`build.rs`, install hooks), `init()` / module-level code.
- Phase 3: lockfiles are not optional, scheduled vulnerability scanning is not optional, abstraction boundary in your own code so you can swap the lib if needed.

**De-emphasize**: Telemetry checks (a library usually can't phone home unless your code calls it in a way that does), HTTP listener checks. The runtime sandboxing question doesn't apply.

**Special concern**: micro-deps. A library doing important work (auth, crypto, parsing, sandbox-escape-relevant operations) with a single maintainer and a few dozen stars is a structural weak point. Either pick a more established alternative, or vendor it (copy the source into your repo, take ownership).

## Network service you deploy

**Examples**: a database, a proxy, a webhook receiver, an inference server.

**Primary risks**:

- Listener bound to the wrong interface (`0.0.0.0` vs `127.0.0.1`).
- Authentication weaknesses or absence.
- Supply-chain compromise that ships in a base image.
- Resource exhaustion / DoS.
- Storage of secrets in logs or telemetry.

**Where to focus**:

- Phase 1: listener bind addresses, auth model, default config (does it ship with admin credentials enabled?).
- Phase 2: whether config or input parsing has injection paths, whether the service trusts request headers it shouldn't, whether secrets land in logs.
- Phase 3: container/VM isolation is not optional, network policies (egress restrictions) are not optional, secrets management (no `.env` in production), TLS posture.

**De-emphasize**: postinstall scripts (the service runs in a container, not on a developer's machine).

## Agent / autonomous-tool harness

**Examples**: WUPHF, a coding-agent CLI, a workflow automator, anything with "agent" or "autonomous" in the README.

**Primary risks**:

- The whole *category* is high-risk by design — you're giving a process credentials and authority to act, then handing it instructions partially controlled by external content (emails, web pages, retrieved documents).
- **Prompt injection from incoming content** is the headline risk. An attacker doesn't need to compromise the agent's code; they need to compromise its inputs.
- Approval-gate bypasses, even legitimate ones (debug flags, "unsafe mode" env vars), become extremely sensitive.
- Tool/MCP integrations: each tool the agent can call is an additional surface.

**Where to focus**:

- Phase 1: what the agent can *do* (what tools it has, what credentials it holds, what actions it can take without human approval).
- Phase 2: the approval gate code paths (when does the gate apply, when does it not), env vars that can disable it, the tool/skill loading pipeline, anything that lets the agent install new capabilities at runtime.
- Phase 3: scoped credentials are not optional, the approval gate stays *on*, sandboxed runtime is not optional. The agent should not have access to anything you can't afford to lose.

**Specific patterns to look for**:

- Skill / tool loading from network sources without integrity checks
- Code paths that let the agent self-modify its prompts or skills
- Lack of audit logging on actions taken
- Telemetry that includes agent inputs/outputs (those contain user data)

## Build plugin / compiler extension

**Examples**: a webpack plugin, a Vite plugin, a Babel plugin, a Go generator, a Rust proc-macro, a Gradle plugin.

**Primary risks**:

- Runs at *build time* with full filesystem and network access.
- Operates on your *source code* — can read it, can rewrite it, can inject things.
- Often deeply transitive — you adopted a framework, the framework pulls in 47 plugins, each plugin can do anything.

**Where to focus**:

- Phase 1: what the plugin actually does to your code (read-only? rewrites? code generation?).
- Phase 2: network access at build time (build-time fetching is a known supply-chain attack), what it writes to disk, file system access patterns.
- Phase 3: hermetic builds (offline build environments) for high-stakes projects, careful review of plugin updates.

**Special concern**: Rust `proc-macro` and `build.rs`, JavaScript build plugins, Gradle plugins — these are the ecosystems with the most demonstrated supply-chain incidents. Treat them with proportionally more skepticism.

## Browser extension / VS Code extension / IDE plugin

**Examples**: literally any extension you install in your browser or editor.

**Primary risks**:

- Extensions get extraordinary access to your activity. Browser extensions can read everything you see and type on the web. Editor extensions can read all your code, all your shell sessions, all your env vars.
- Extension stores have weaker review than app stores.
- Auto-updates routinely happen without user awareness.

**Where to focus**:

- Phase 1: publisher identity (in the extension store, not just the source repo), permissions requested.
- Phase 2: where data goes — even more important than usual because extensions have casual access to your full session.
- Phase 3: don't auto-update extensions you can't easily re-review; consider periodic audits of installed extensions.

**De-emphasize**: standard supply-chain checks (the deploy target is the extension store, not your CI).

**Special concern**: extension store ownership transfers. A popular extension can be sold to a new owner who pushes an update that adds telemetry/malware to a userbase that already trusted the previous owner. This has happened repeatedly.

## Cross-cutting: How to choose

When you don't know which archetype the repo fits, start with these questions:

1. Does it run with your privileges, in your process, or in its own sandbox?
2. Does it have network access? Inbound, outbound, both?
3. Does it store credentials or have access to them?
4. Does it run at install time, build time, runtime, or all of the above?
5. Does it ship through a registry with weak provenance (npm, PyPI, VS Code marketplace) or a stronger one (GitHub Releases with signing, distro packages)?

The answers tell you which archetype fits and therefore which checks deserve the most attention. The methodology in Phases 1-3 is the same; this reference just helps you allocate effort.
