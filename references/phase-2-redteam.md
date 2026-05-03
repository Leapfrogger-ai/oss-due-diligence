# Phase 2 — Adversarial Red-Team

Phase 2 is where you go looking for the specific *shapes* of bad behavior. The framing shifts from "does this look healthy?" to "if this repo were trying to hide something, where would it be hidden?"

The methodology: enumerate the known attack patterns, run a targeted check for each, report what was found and what wasn't. Vague reassurance is worse than useless here — the user needs to know which wires you actually traced.

This phase has eight categories. Run all eight in any non-trivial review. They're independent — finding nothing in one doesn't tell you anything about the others.

## 1. Phone-home, telemetry, and "feature calls"

Goal: catalog every byte of data that leaves the user's machine, and verify each destination matches a stated purpose.

You already collected the URL list in Phase 1. Now classify each:

| Category | What's expected | What's a flag |
|---|---|---|
| Upstream model APIs (`api.openai.com`, `api.anthropic.com`, etc.) | If the project is an LLM tool | If it isn't |
| Package registries (`registry.npmjs.org`, `pypi.org`) | Setup/install paths only | At runtime in normal flow |
| GitHub (`github.com`, `api.github.com`) | Update checks, release downloads | Anything else |
| Project's own domain (`app.<project>.com`) | Documented features | Undocumented "telemetry", first-run pings, license checks |
| Anything else | Nothing — investigate | All of it |

For each call to the project's own domain, find the callsite and read what's being sent. Look for:

- User identifiers (email, machine ID, hostname)
- Config contents
- Usage statistics
- File contents or paths

Specifically search for:

```bash
# Common telemetry/analytics SDK names
grep -rn 'segment\|mixpanel\|amplitude\|datadog\|sentry\|posthog\|honeycomb' --include="*.go" --include="*.py" --include="*.ts" --include="*.js"

# "Anonymous usage" patterns
grep -rn 'telemetry\|analytics\|usage_stats\|opt_in\|first_run' --include="*.go" --include="*.py" --include="*.ts"
```

If telemetry exists, check whether it has a clear opt-out and whether the README documents it. Undocumented telemetry is the relevant flag, not telemetry itself.

## 2. Time, environment, and event triggers (sleeper-cell shapes)

Goal: find any code path that activates only under specific conditions — a date, an env var, a hostname, a network response.

### Date- and time-based triggers

```bash
# Go
grep -rn 'time.Date(\|time.Now().After(\|time.Now().Before(' --include="*.go" | grep -v "_test.go"

# Python
grep -rn 'datetime(' --include="*.py" | grep -v "test"
grep -rn 'datetime.now()' --include="*.py" | grep -A 2 -B 2 'if\|>\|<'
```

Most matches will be benign (cron schedules, calendar features, log rotation). What you're looking for is a hardcoded future date used as an `if`-gate to enable some code path. Note the dates and check what each gate controls.

### Environment-variable-gated behavior

You already have the env var list from Phase 1. Now go through each unusual-looking one (anything that isn't an obvious `*_API_KEY`, `HOME`, `PATH`, `*_URL`, etc.) and find what it controls.

```bash
# Show the gates
grep -rn 'os.Getenv("SUSPICIOUS_NAME")' --include="*.go"
```

The most concerning shape: an env var that, when set, disables a security check ("debug mode", "skip verification", "trust everything"). These exist for legitimate reasons in legitimate code — but they're also the canonical place to hide a bypass. Read the surrounding code carefully and verify the comment / commit history justifies the gate.

Any env var that disables auth, skips signature verification, allows insecure transport, or bypasses an approval flow needs to be specifically called out in the report.

### Hostname / machine-targeted code

```bash
grep -rn 'os.Hostname\|gethostname\|/etc/hostname\|os.uname' --include="*.go" --include="*.py" --include="*.ts"
```

If the code reads the hostname and branches on it, find out why. Legitimate uses exist (cluster coordination, hostname-based config). "Run X if hostname matches Y" is a known C2-style pattern.

### Network-condition-gated code

Code that only activates after receiving a specific response from a remote endpoint:

```bash
# Look for downloaded-then-executed content
grep -rn 'Get(\|.*Body\|json.Decode' --include="*.go" | grep -v "_test.go" | head
```

You're looking for the pattern: fetch content from network → parse it → use the result as code/config that changes behavior. This is how a clean binary becomes a dirty binary at runtime, with nothing in the source code to find. The defense is: any remote-fetched content should not be used to alter execution paths, only as data.

## 3. Hidden execution paths in the language's own loaders

Every language has a "runs automatically on import/startup" hook. These are the canonical hiding places.

### Go: `init()` functions

```bash
grep -rn '^func init()' --include="*.go" | grep -v "_test.go"
# Then read each one
```

Every `init()` function runs when its package is imported, in dependency order, before `main()`. Inspect each: should be small, deterministic, and visibly do nothing surprising (registry registration, default value setup). Anything that does I/O, network calls, file writes, or starts goroutines in `init()` deserves a careful read.

### Python: module-level code, `__init__.py`, `sitecustomize`

```bash
# Module-level code that isn't inside a function/class
grep -rn '^[a-zA-Z]' --include="*.py" | grep -v ":#\|:def \|:class \|:import \|:from " | head

# Always-loaded files
find . -name '__init__.py' -exec wc -l {} \; | sort -rn | head
find . -name 'sitecustomize.py' -o -name 'usercustomize.py'

# .pth files run arbitrary code on Python startup
find . -name '*.pth'
```

Python is famously easy to hide things in because *everything* at module level runs on import. A `__init__.py` should be tiny; a 200-line `__init__.py` is a smell.

### JavaScript / Node

The big one is **package.json `scripts`**, especially `preinstall`, `install`, `postinstall`, `prepublish`, `prepare`. These run on `npm install` — they're THE classic supply-chain attack vector.

```bash
# Read every package.json's scripts block
find . -name 'package.json' -not -path './node_modules/*' -exec sh -c 'echo "=== $1 ==="; cat "$1" | python3 -c "import json, sys; d=json.load(sys.stdin); print(json.dumps(d.get(\"scripts\", {}), indent=2))"' _ {} \;
```

Any postinstall script that downloads things, especially across the network, must be read line-by-line. The acceptable pattern: download a release artifact from a known source, verify a SHA256/signature against a published checksum file, fail closed on mismatch. Anything else — silent fail, no verification, fetching from a third-party server — is a flag.

### Rust

`build.rs` runs at compile time with full filesystem and network access. Any `build.rs` in a dependency you don't recognize warrants a read.

```bash
find . -name 'build.rs' | head
```

### Other languages

Each has its own equivalent: Ruby's `extconf.rb`, PHP's autoloaders, etc. The principle: find the language's "this runs without anyone calling it" mechanism and audit it.

## 4. Reverse-shell, dynamic-code, and obfuscation patterns

These are the patterns that show up in real malware. Most matches will be false positives — that's fine, the cost of checking is low.

```bash
# Reverse shells
grep -rn '/dev/tcp/\|nc -e\|bash -i\|/bin/sh -i\|sh -i\|mkfifo' --include="*.go" --include="*.py" --include="*.sh" --include="*.ts" --include="*.js"

# Dynamic code execution
grep -rn '\beval(\|\bexec(\|Function(\|new Function\|setTimeout.*string\|setInterval.*string' --include="*.py" --include="*.ts" --include="*.js"

# Go-specific dynamic loading
grep -rn 'plugin.Open\|reflect.MakeFunc' --include="*.go"

# Obfuscation: base64 → decode → execute is a classic
grep -rn 'base64.*Decode\|atob(\|fromCharCode' --include="*.go" --include="*.py" --include="*.ts" --include="*.js"

# Hex/octal-encoded strings (rare in clean code)
grep -rn '\\x[0-9a-f]\{2\}\\x[0-9a-f]\{2\}\\x[0-9a-f]\{2\}' --include="*.go" --include="*.py" --include="*.js" --include="*.ts"

# Suspicious TLDs sometimes used by malware infrastructure
grep -rEn 'https?://[a-z0-9.-]+\.(ru|cn|tk|xyz|top|click|ml|ga|cf)' \
  --include="*.go" --include="*.py" --include="*.js" --include="*.ts" --include="*.sh" --include="*.json" --include="*.yml"
```

For each match, look at the context. Most `eval()` matches will be in test files or AST utilities. The signal is: dynamic code execution being fed *user-supplied* or *network-fetched* input. That's the dangerous shape.

For base64: the pattern to worry about is `base64-decode → execute`, `base64-decode → write to disk → execute`, or `base64-decode → eval`. Encoded image data, encoded keys, encoded JWT payloads, etc. are all benign.

## 5. Supply-chain footholds

This is the largest attack surface for any non-trivial project — the maintainer themselves doesn't have to be hostile for you to get owned.

### Direct dependencies — the package list

For each ecosystem, dump the full direct-dep list and review it.

```bash
# Go
cat go.mod | grep -E '^\s*[a-zA-Z]' | head -50

# Python
cat requirements*.txt pyproject.toml setup.py 2>/dev/null

# Node
cat package.json | python3 -c "import json,sys; d=json.load(sys.stdin); [print(k) for k in (list(d.get('dependencies',{}).keys()) + list(d.get('devDependencies',{}).keys()))]"

# Rust
grep -A 50 '\[dependencies\]' Cargo.toml
```

Look for:

- **Typosquats**: `requets` instead of `requests`, `colourama` instead of `colorama`, `lodassh` instead of `lodash`. Cross-check unfamiliar package names against the ecosystem's registry.
- **Single-author micro-deps doing critical work**: if a dependency has one maintainer and 30 stars and is doing crypto, parsing, or auth, that's a weak link.
- **Packages whose name suggests one thing but description says another.**
- **Recently transferred packages**: a package whose ownership recently changed hands is a known attack pattern.

### Lockfile presence and integrity

```bash
ls -la go.sum package-lock.json yarn.lock pnpm-lock.yaml Pipfile.lock poetry.lock Cargo.lock 2>/dev/null
```

Lockfiles aren't optional for this kind of review. Without one, every build can pull a different version, including a malicious update published 5 minutes ago. With one, the user can pin and audit deliberate updates.

If a Go project has `go.sum`, `go mod verify` will fail if any module's hash doesn't match — that's the built-in defense, free.

### Indirect (transitive) dependencies

The list of *direct* deps you can read in 5 minutes; transitive deps can be in the hundreds. Two practical approaches:

```bash
# Go: full module graph
go mod graph 2>/dev/null | head -50

# Run a vulnerability scanner — the modern minimum
# Pick whichever is available in your environment:
osv-scanner --recursive .                 # universal, by Google
trivy fs --scanners vuln,secret,misconfig . # universal, by Aqua
govulncheck ./...                          # Go-specific, by Go team
npm audit                                  # npm-specific
pip-audit                                  # Python-specific
cargo audit                                # Rust-specific
```

These tools cross-reference deps against published vulnerability databases. They miss novel attacks but catch known-bad packages instantly.

### CI and build-time deps

The `.github/workflows/*.yml` files are themselves a dependency surface. Each `uses:` line is a piece of code that runs in your CI with whatever permissions you grant.

```bash
# Find every action used and pin status
grep -rn 'uses:' .github/workflows/*.yml | grep -v '^#'
```

Two things to verify:

- **Pinned to a full SHA, not just a tag.** `actions/checkout@v4` lets the maintainer of `actions/checkout` retarget the `v4` tag to malicious code; `actions/checkout@<full-40-char-sha>` does not.
- **Acceptable provenance.** Actions from `actions/`, `github/`, well-known orgs are different from a one-person `random-user/secret-scanner` action.

## 6. Dangerous CI workflow patterns

GitHub Actions has specific configurations that turn a public repo into a credential-leak machine.

```bash
# pull_request_target is the dangerous one — it runs on PR opens from forks
# WITH access to secrets. Almost always misused.
grep -l 'pull_request_target' .github/workflows/*.yml

# workflow_run can be safe but the trigger needs to be scoped
grep -A 5 'workflow_run' .github/workflows/*.yml

# repository_dispatch lets external API calls trigger workflows
grep 'repository_dispatch' .github/workflows/*.yml
```

For each match:

**`pull_request_target`** — almost always wrong. The combination of "checks out PR code" + "has access to secrets" is the classic exfiltration setup. Acceptable uses are narrow: labeling PRs, posting comments on PRs without checking out their code. Any workflow that runs `pull_request_target` AND does `actions/checkout` with `ref: ${{ github.event.pull_request.head.sha }}` is exposing secrets to arbitrary contributor code.

**`workflow_run`** — fine if scoped to workflows in the same repo. Dangerous if it runs in response to a workflow that itself runs on PRs.

**`repository_dispatch`** — find what role/token can trigger it.

### Workflow permissions

```bash
# Default permissions for the repo
grep -A 5 '^permissions:' .github/workflows/*.yml | head -40
```

The good pattern: top-level `permissions: {}` (empty floor) with explicit per-job grants of only what's needed. The bad pattern: no `permissions:` block at all, which means the workflow gets the org default — which historically has been `write` on everything.

### Secrets exposure in workflow code

```bash
# Find every use of secrets.* and verify the steps that reference them
# don't shell-interpolate them into commands controlled by external input
grep -B 2 -A 3 'secrets\.' .github/workflows/*.yml
```

The danger pattern: `run: echo "Hello ${{ github.event.pull_request.title }}"` — that's shell-injectable from PR titles. Same goes for `github.head_ref`, `github.event.issue.body`, etc. If the workflow has access to secrets *and* shell-interpolates external input, you have an exfil path.

## 7. Static analysis (SAST) and committed secrets

The patterns this skill greps for in Phase 2 are coarse — they're tuned for high precision (few false positives) and miss things that targeted SAST tools catch. Run a real SAST scan against any project you're seriously considering adopting; it covers the long tail of bug classes that human review misses.

```bash
# semgrep — best general-purpose, free, runs offline
semgrep --config=auto .

# CodeQL — free for public repos, deeper analysis, requires GitHub
# (usually run via .github/workflows/codeql.yml in the project itself)

# Language-specific:
gosec ./...                           # Go
bandit -r .                           # Python
brakeman                              # Ruby on Rails
cargo-audit / cargo-geiger            # Rust (vulns + unsafe code)
```

A few minutes of `semgrep --config=auto` against any non-trivial codebase will surface findings worth reading. Most are not exploitable, but the *distribution* of findings is itself a signal: a project with 3 medium-severity matches looks different from one with 200.

### Committed secrets (gitleaks / trufflehog)

Even when current files are clean, the *git history* may have secrets that were committed and then "removed" (still in history). Phase 1 covers this in passing; for Phase 2 it's a focused check:

```bash
# gitleaks — scans full history by default
gitleaks detect --no-banner --redact

# trufflehog — also scans across forks/PRs/issues if pointed at GitHub
trufflehog git file://. --only-verified
```

Findings here are serious. A project with committed secrets in history has had those secrets exposed for as long as the commit has been public — even if "rotated" since, they were exposed. The follow-up question is: does the project have a pattern of leaks (multiple findings across time), or did this happen once and get cleaned up properly?

The `scripts/scorecard-local.sh` helper runs both `gitleaks` and `semgrep` automatically.

## 8. Provenance and signing — what the project commits to

Beyond static checks, look at what cryptographic claims the project actually makes about its own artifacts. This is the producer-side counterpart of what's covered in `references/release-engineering.md`.

```bash
# Look at the most recent few releases
gh release list --repo <org>/<repo> --limit 5
gh release view <latest-tag> --repo <org>/<repo> --json assets --jq '.assets[].name'
```

Categorize what you see:

| Asset type | Indicates | Verifiable with |
|---|---|---|
| `*.intoto.jsonl` | SLSA provenance attestation | `slsa-verifier verify-artifact` |
| `*.sig`, `*.cosign.bundle` | cosign signature on the artifact | `cosign verify-blob` |
| `sbom.cdx.json`, `sbom.spdx.json` | Software Bill of Materials | `bomctl`, `cyclonedx-cli`, manual jq |
| `checksums.txt` | Integrity manifest (SHA256) | `sha256sum -c` |
| (none of the above) | Unsigned artifacts | Trust-by-vibes |

Verify what's there. It's a cheap action, and verification *failure* is one of the few things that justifies a hard "don't use this" verdict — successful tampering isn't supposed to look like passing verification, so a verification failure means either the project's release process is broken (still bad) or something more serious.

```bash
# Verify SLSA provenance against a downloaded artifact
slsa-verifier verify-artifact <artifact> \
  --provenance-path <artifact>.intoto.jsonl \
  --source-uri github.com/<org>/<repo>

# Verify a cosign signature
cosign verify-blob \
  --bundle <artifact>.cosign.bundle \
  --certificate-identity-regexp "https://github.com/<org>/<repo>/.*" \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  <artifact>
```

For projects with no provenance or signing at all: that's normal for the OSS world today, not by itself disqualifying. But it does change Phase 3's recommendation — you're now in "build from source you reviewed, never trust prebuilt artifacts" territory, because the project provides nothing for you to verify against.

## Phase 2 verdict shape

Structure the Phase 2 output the same way the methodology was run — what was checked, what was found, what wasn't found.

For each of the eight categories:

- **What I looked for** (the specific patterns, the specific files)
- **What I found** (concrete: "this env var disables this check, see file:line")
- **What that implies** (your interpretation, not just the raw fact)

If a category came back clean, say so explicitly: "Searched for date-gated behavior in non-test code; only two `time.Date(` usages found, both in cron-style scheduling helpers — no logic-bomb shapes." That's a much stronger statement than "looks fine."

End with a one-line verdict that takes the Phase 1 result, the Phase 2 findings, and the user's stated context (what they'll use this for) and produces a recommendation. If the user hasn't told you their context, ask — "use it on a dev laptop in a sandbox" and "embed it in a production payment flow" deserve different answers from the same evidence.
