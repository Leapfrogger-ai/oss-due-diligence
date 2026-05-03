# Phase 3 — Defensive Operating Posture

Phases 1 and 2 answered "is this repo okay *today*?" Phase 3 answers "how do we work with it safely *over time*?" — which is a different question with a different answer.

A clean Phase 1 + 2 result tells you the code, contributors, and supply chain look healthy at the moment of review. None of that prevents the next release from introducing a backdoor, a dependency from being compromised, a maintainer's account from being phished, or an unrelated decision (a change in license, a change in funding, a change in scope) from making the project a bad fit later. Trust in software is a moving target.

Phase 3 is the practices for keeping up with that. Use it whenever the user has decided — or is deciding — to actually adopt the project: install it, depend on it, fork it, ship it.

The practices are organized in four layers, ordered roughly from "before you commit" to "after you've been using it for a year."

## Layer 1 — Initial adoption: pin, build, verify

Before the project becomes load-bearing, do these:

**Pin to a specific commit SHA**, not a branch and not a tag. Tags can be retargeted by their maintainer; branches obviously move. A SHA is a content-addressed reference — the only way it changes is if SHA-256 collisions become practical.

```bash
# Get the SHA of the version you reviewed
git rev-parse HEAD

# Pin it in your dep file
# Go: go.mod with `replace` directive or full pseudo-version
# package.json: "wuphf": "github:nex-crm/wuphf#<sha>"
# Cargo: Cargo.toml with `rev = "<sha>"`
```

**Build from source rather than installing a prebuilt binary.** The release tarball or npm-distributed binary depends on the maintainer's release token being uncompromised. Building from source depends only on the source you reviewed. The skill of doing this is mostly: read the README, find their build command, run it.

**Verify the dependency tree.** Run `go mod verify`, `npm audit signatures`, `cargo verify-project`, etc., depending on language. These check cryptographic hashes against what was published.

**Run it once under instrumentation** to verify the network behavior matches what the source review predicted. Tools depend on platform:

```bash
# Linux: see every syscall the binary makes
strace -f -e trace=network,openat,connect ./binary 2>&1 | head -200

# macOS / general: outbound network monitoring
# - Little Snitch (paid, GUI)
# - LuLu (free, GUI, Patrick Wardle)
# - tcpdump for raw packet capture: tcpdump -i any -n 'host not 127.0.0.1'

# Cross-platform: run it inside a network namespace / container with logged egress
```

If the source review said "it talks to these N endpoints" and the runtime trace shows it talking to N+1 endpoints, you have a discrepancy to investigate before you deploy.

## Layer 2 — Sandboxing the runtime

The right blast radius depends on what the tool does. Match the sandbox to the surface.

### For local CLI tools

A separate user account, a dev VM, or a container is enough. Don't run a freshly-adopted tool with your daily credentials, your shell history, your SSH keys mounted in the same directory tree.

```bash
# Quick container with the repo mounted
docker run -it --rm -v $(pwd):/work -w /work golang:1 bash

# macOS: separate user account is the simplest real sandbox
# (System Settings → Users & Groups → Add account)
```

### For agent harnesses or anything with credentials

Two specific concerns:

- **Credential blast radius.** Use scoped, rotatable credentials. For LLM APIs that means workspace-scoped keys (Anthropic Workspaces, OpenAI Projects) so a compromise lets the attacker burn your test budget, not your whole account. For services like Slack, Gmail, GitHub — use a *separate* test workspace, account, or org. Not your prod identity.
- **Approval gates.** If the tool has a "require human approval before action" mode, use it. The rationale: prompt-injection from incoming content (an email or message that tells the agent to do something hostile) is a real attack class, and the load-bearing defense is that you click "approve." Don't disable it for convenience.

Never give a freshly-adopted tool your only copy of any credential. If revoking it ruins your day, it shouldn't have been issued.

### For libraries linked into your code

Sandboxing is harder — you've imported their code into your process. The defense shifts to: tests, code review of how you use them, and making the dependency replaceable so a future security event doesn't trap you.

- Wrap the third-party library in a thin internal interface. Never let its types leak across module boundaries in your codebase. If you have to swap it out in a hurry six months from now, you want one file to change, not 200.
- Test the library's behavior under adversarial input. Most library bugs that turn into your CVEs are "library does the wrong thing on malformed input" — fuzz it before you trust it.

### For network-facing services

Run them with the smallest possible filesystem and network access. The container/sandbox question stops being optional. AppArmor, SELinux, seccomp, gVisor, Firecracker — pick what fits your stack, don't run unsanitized network code with unrestricted egress and a writable filesystem.

## Layer 3 — Dependency hygiene as a continuous process

Pinning isn't the same as ignoring. Pinned dependencies still need:

### The four highest-leverage individual defenses

These are the small, concrete settings that prevent entire attack classes. If you do nothing else from this Layer, do these four. Each takes a minute.

**1. Disable install scripts globally on machines that run untrusted installs.**

The npm `postinstall` (and pip `setup.py`, gem extconf) attack class is the most demonstrated supply-chain technique today, by margin. It's blocked at the source by:

```bash
# npm — set in user-level .npmrc, applies to every install
npm config set ignore-scripts true

# pnpm
pnpm config set ignore-scripts true

# yarn
yarn config set enable-scripts false
```

For pip, the equivalent is structural: `pip install --require-hashes` won't install a package whose hash doesn't match a pre-pinned manifest. Combined with hash-pinned `requirements.txt`, this neutralizes the same attack class.

The cost is real but small: a handful of legitimate packages (esbuild, sqlite3 native bindings, a few others) genuinely need install scripts and will need a per-package allowance. Nearly everything else is fine without.

**2. Pin everything to lockfiles, and use the strict lockfile-enforcing install command in CI.**

```bash
npm ci          # NOT npm install — fails if lockfile is stale
pnpm install --frozen-lockfile
yarn install --immutable
pip install --require-hashes -r requirements.txt
cargo build --frozen
go mod download    # plus go mod verify
```

The `install` command of every package manager will silently update the lockfile if it can't satisfy the deps as pinned. The `ci` / `frozen` / `immutable` flavors fail loudly instead. You want fail loudly. Set this everywhere, especially in CI.

**3. Pin GitHub Actions to full SHAs, not version tags.**

A version tag (`@v4`) is mutable — the action's maintainer can repoint it. A full SHA cannot be repointed without breaking the cryptographic identity. Tools that automate this:

```bash
ratchet pin .github/workflows/*.yml    # adds SHAs, keeps tag in comment
pinact run                             # alternative, similar UX
```

Add a CI job that re-runs `ratchet check` and fails if anything's unpinned, so an unpinned action can't sneak in via a future PR.

**4. Enforce branch protection on any branch you deploy from.**

```text
Required:
  - Pull request before merging
  - At least 1 approving review (2 for sensitive repos)
  - Required status checks must pass (your CI, your scanners)
  - Conversations must be resolved
  - Linear history
  - Signed commits
  - Block force pushes
  - Block branch deletion
  - Apply rules to administrators (no bypass)
```

This is the Amazon two-person review rule, codified. The rule is only as strong as its enforcement — "apply to administrators" matters, otherwise a stressed-out maintainer at 5pm Friday can bypass the whole thing. The recent Kiro outages at Amazon happened because this gate was bypassed; the fix was to reinstate it without exceptions.

### Lockfile integrity

```bash
# Verify on every fresh checkout / CI run
go mod verify
npm ci  # NOT npm install — `ci` enforces the lockfile
cargo verify-project
```

Use `npm ci` (not `npm install`) in CI. `install` will silently update the lockfile if it can't satisfy the deps; `ci` fails. You want fail.

### Vulnerability scanning, scheduled

Don't run scanners only at adoption time. Schedule them — daily for active projects, weekly for stable ones.

```bash
# Pick whichever is in your stack:
osv-scanner --recursive .          # multi-ecosystem
trivy fs --scanners vuln,secret .  # multi-ecosystem
grype .                             # multi-ecosystem
govulncheck ./...                   # Go
npm audit                           # npm
pip-audit                           # Python
cargo audit                         # Rust
```

Wire one of these into CI. A new CVE published against a dep you already have shouldn't take a week to hear about.

### Dependabot / Renovate, but with human review

Auto-merging Dependabot PRs is convenient and dangerous. The compromise: enable Dependabot/Renovate for *notification* and *PR creation*, require human review before merge. The review is fast for most updates (read the changelog and diff). It's the postinstall, build-script, and CI-workflow-touching updates that warrant a careful look — that's where attacks land first.

### Update discipline

When you update a dep:

1. Read the release notes.
2. Read the diff between the old and new versions, at least for direct deps. (`git diff <old>..<new>` in the dep's repo, or `npm diff`/`go diff` tooling.)
3. Run your tests.
4. Run the vulnerability scanners again.
5. Update the lockfile, commit, deploy.

For your most critical deps, set up a simple notification loop: you should hear about new releases before you stumble on them in a PR.

## Layer 4 — Forking and maintaining your own copy

If you fork upstream rather than just depending on it, the responsibility model changes. You're now the publisher. Everything Phase 1 and Phase 2 looked for in the upstream — your fork now owes those properties to *its* downstream users (which might be just you, a year from now, who has forgotten what's in there).

### Build reproducibly

Pin your build environment. Use a Dockerfile or a Nix flake or a `goreleaser` config — something that produces the same binary from the same source on different machines. Reproducible builds are the foundation of "this binary corresponds to this source" claims.

### Sign your releases

The modern minimum: `cosign sign-blob` for binary artifacts. Free, no PKI to manage (uses keyless signing with OIDC), produces a verifiable attestation.

```bash
cosign sign-blob --bundle wuphf.bundle wuphf-bin
cosign verify-blob --bundle wuphf.bundle --certificate-identity ... wuphf-bin
```

For Go modules, GitHub's automatic provenance (`actions/attest-build-provenance`) is the lowest-effort step.

### CI hygiene on the fork

Adopt the patterns Phase 2 looked for in upstream:

- Pin actions to full SHAs. (`ratchet` is one tool that automates this.)
- Set the repo-default workflow permissions to read-only (Settings → Actions → Workflow permissions → "Read repository contents permission").
- Require signed commits on protected branches.
- Don't add `pull_request_target` to anything unless you understand exactly why.
- Turn on GitHub's secret scanning and push protection (free).

### Track upstream

You forked because you wanted control, not because you wanted to abandon upstream improvements. Keep the connection alive:

- Add upstream as a remote: `git remote add upstream <url>`.
- Watch upstream releases (GitHub → Watch → Releases only).
- Periodically (monthly is reasonable) review the upstream diff: `git log <last-merged>..upstream/main`.
- When you pull upstream changes in, that's a good moment to *re-run Phase 1 and Phase 2 against the diff*. The methodology is the same — you're just narrowing the scope to changed files.

This is the iterative use case the skill is designed for: not a one-shot review at adoption, but a recurring lightweight review at every upstream sync.

## Layer 5 — Incident readiness

Even with all of the above, assume eventually something will go wrong with a dependency. Plan for it.

- **Inventory.** Know what you depend on and what version. SBOM tooling (`syft`, `cdxgen`, `cyclonedx-cli`) generates this from a checkout. Re-generate on every release. When a CVE drops on Friday afternoon, you want to be able to answer "do we use this?" in 30 seconds.
- **Rotation drills.** Practice rotating each credential type your dependencies have access to. The first time you do it shouldn't be during an incident.
- **Replacement plan.** For your most critical deps, know what your replacement looks like. Even if it's "we'd write a worse version of this ourselves in two days" — having thought about it once is worth a lot.
- **Pin-able forks for critical deps.** For deps you really can't live without, having a fork ready (even unmaintained) means an upstream incident doesn't immediately stop your work.

## Phase 3 verdict shape

Phase 3's output isn't a yes/no — it's a posture statement and a checklist of practices. The structure that works:

```text
You're [adopting / forking / depending on] this project. Based on the
review, here's the operating posture I'd recommend:

**At adoption:**
- [Specific pinning recommendation]
- [Build-from-source vs binary recommendation]
- [Initial verification step]

**Sandboxing:**
- [What level of containment matches the threat surface]
- [Specific credential / scoping recommendations]

**Ongoing:**
- [Scanner setup]
- [Update review process]
- [Re-review trigger]

**For the specific risks Phase 2 surfaced:**
- [Targeted mitigations for each non-clean Phase 2 finding]
```

Tailor the depth to the user's stated context. A solo developer using an LLM CLI on their laptop doesn't need an SBOM pipeline. A team embedding a library in a production service does. Ask if you don't know.
