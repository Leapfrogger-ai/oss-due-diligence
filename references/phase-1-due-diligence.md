# Phase 1 — General Due Diligence

The goal of Phase 1 is to answer: **is this what it claims to be, and does the surface look healthy?** It's not yet trying to find adversarial behavior — that's Phase 2. It's trying to establish whether the project is a legitimate, well-maintained piece of software made by identifiable people, with reasonable practices.

A clean Phase 1 doesn't mean the repo is safe. A *failing* Phase 1 means you usually don't need Phase 2 — if the contributors are anonymous accounts created last week and the org isn't verified, you have your answer.

## 1. Identity & provenance

The first question is: who actually made this, and are they who they say they are?

**Org / publisher.** If the repo is under a GitHub organization, check whether the org is verified (GitHub shows a "Verified" badge with the controlled domain) and whether the domain matches a real entity you can find independently. A verified `acme-corp` org controlling `acme.com`, where `acme.com` resolves to a real product website with real people, is one signal. An org with no verified domain, no public members, and a generic name is a different story.

**Contributors.** Pull the contributor list (`https://github.com/<org>/<repo>/graphs/contributors`). For each non-bot contributor:

- How old is the GitHub account?
- Do they have other public activity, a profile, a stated employer?
- Do those claims line up with independent sources (LinkedIn, X, conference talks, the company's "team" page)?

You're looking for *consistency*, not perfection. Real people have inconsistencies. Fake or compromised accounts tend to have a thin, recently-constructed appearance with no independent footprint.

**The "claude" account, "github-actions[bot]", "renovate[bot]", and similar.** These are common, expected co-author entries on commits made by AI tools or automation. The legitimate Anthropic Claude account is `github.com/claude` and is linked to `@anthropics`. Don't flag these as suspicious by default — but verify they're the canonical accounts, not lookalikes.

**Activity shape.** A repo with a single contributor, 2-week history, and zero issues/PRs is a different risk than a 4-year project with 50 contributors and a healthy issue queue. Neither is automatically bad — a one-person utility from a known maintainer is fine — but the combination of "looks polished" + "no history, no community" deserves a second look.

## 2. License & legal posture

Verify the LICENSE file is real, attributes copyright to a coherent entity, and matches a known license (MIT, Apache-2.0, BSD-*, GPL variants, MPL). Custom licenses with unusual clauses ("you may use this only with our hosted service", "we may revoke this at any time", source-available) aren't malicious but change what you can do — surface them.

If the README says "MIT" but the LICENSE file says something else, that's a real problem: you can't legally rely on what the README claims.

## 3. Stated purpose vs. actual code

Read the README's claim of what the project does, then check whether the code matches. Mismatch is a flag.

```bash
# Quick scope check
find . -type f -not -path './.git/*' | wc -l
find . -name '*.go' -o -name '*.py' -o -name '*.ts' -o -name '*.js' -o -name '*.rs' | xargs wc -l 2>/dev/null | tail -1
git log --oneline | wc -l
git log --pretty=format:'%aI' | tail -1   # first commit date
```

A README that says "minimal CLI" with 200k lines of code isn't necessarily lying, but you need to understand the gap. Look at the directory structure: are there modules that aren't mentioned anywhere in the README? Why are they there?

## 4. The high-risk surface — what to grep for

These are the specific things you want to see and understand in any non-trivial codebase. Not red flags by themselves — every real program does most of these — but you need to know *what* it does and *to whom*.

### Network endpoints

Find every hardcoded URL the binary will reach.

```bash
# Go
grep -rn '"https\?://' --include="*.go" 2>/dev/null | \
  grep -v "_test.go" | grep -oE '"https?://[^"]+"' | sort -u

# Python
grep -rn 'https\?://' --include="*.py" 2>/dev/null | \
  grep -oE '["\x27]https?://[^"\x27]+["\x27]' | sort -u

# Node/TS
grep -rn 'https\?://' --include="*.ts" --include="*.js" 2>/dev/null | \
  grep -oE '["\x27`]https?://[^"\x27`]+["\x27`]' | sort -u
```

For each remote URL, ask: is this expected given the README's description? If the project is a CLI calculator and it talks to a metrics endpoint, that's worth a question. If it's an LLM client and it talks to `api.openai.com`, that's expected.

For each URL on the project's *own* domain (e.g. `app.example.com`), trace what data is sent there. That's where telemetry, license-check pings, and "feature" calls hide.

### Subprocess execution

Find what external programs the code spawns, and how arguments are constructed.

```bash
# Go
grep -rn 'exec.Command\|exec.CommandContext' --include="*.go" | grep -v "_test.go"

# Python
grep -rn 'subprocess\.\|os\.system\|os\.popen\|os\.exec' --include="*.py"

# Node
grep -rn 'child_process\|spawn\|exec(' --include="*.ts" --include="*.js"
```

Two things to verify: (a) the list of executables matches the README's promises (a tool that says it uses git, ssh, and tmux should not also be running curl to some endpoint), and (b) arguments are passed as discrete arrays, not concatenated into shell strings — the latter is shell-injection territory.

### Secret/credential handling

```bash
# Where do credentials live and how are file permissions set?
grep -rn 'WriteFile\|os.OpenFile' --include="*.go" | grep -i "token\|secret\|key\|cred"
grep -rn '0o600\|0o700\|0600\|0700' --include="*.go"  # restrictive perms = good

# Do they pull from a known set of env vars?
grep -rn 'os.Getenv\|os.LookupEnv' --include="*.go" | grep -v "_test.go" | \
  grep -oE 'Getenv\("[^"]+"\)|LookupEnv\("[^"]+"\)' | sort -u
```

You're looking for: are secrets stored with restrictive file permissions (`0600`)? Is there a sane convention (e.g., `XDG_CONFIG_HOME/<app>/config.json`)? Are there any env vars whose name or behavior looks unusual?

### HTTP servers and listeners

If the project runs an HTTP server (agent harnesses, dev tools, daemons), check:

```bash
grep -rn 'ListenAndServe\|http.Server\|net.Listen' --include="*.go" | grep -v "_test.go"
```

For each listener:

- Does it bind `127.0.0.1` (loopback) or `0.0.0.0` (all interfaces)? Loopback-only is the safe default for local tools; `0.0.0.0` means anyone on your network can hit it.
- Is there authentication? What kind?
- Are there CORS / DNS-rebinding protections? (Loopback-only listeners are still reachable via DNS rebinding from a malicious webpage; the defense is checking the `Host` header and `RemoteAddr` together.)

## 5. Code quality signals

These don't prove safety, but their presence is a positive signal that the maintainers are thinking about the right things:

- `go.sum`, `package-lock.json`, `Cargo.lock`, `poetry.lock`, `requirements.txt` with hashes — locked deps means upgrades are deliberate
- Pinned GitHub Action versions (full SHA, not just `@v3`) — defense against tag-retargeting
- `permissions: {}` defaults in workflows — least-privilege by default
- A `SECURITY.md` or vulnerability disclosure policy
- Pre-commit hooks for secret scanning (`secretlint`, `gitleaks`, etc.)
- Tests that enforce security invariants (e.g., "every protected route has auth middleware")
- Dependabot / Renovate configured
- CodeQL / Semgrep / similar in CI

Their absence isn't proof of badness — most small projects don't have all of these. But projects that have *most* of them have visibly thought about supply-chain hygiene, and that correlates with having thought about other threats too.

### OpenSSF Scorecard

OpenSSF Scorecard is the de facto industry tool for measuring this category mechanically. It runs ~18 automated checks against any GitHub repo and produces 0–10 scores for each: Branch-Protection, Code-Review, Token-Permissions, Pinned-Dependencies, Signed-Releases, Dangerous-Workflow, SAST, Vulnerabilities, Maintained, and others.

Two ways to get the score:

```bash
# 1. Public dataset — instant for any tracked repo (1M+ scanned)
curl -s "https://api.scorecard.dev/projects/github.com/<org>/<repo>" | jq

# 2. Run locally for repos not in the dataset (or for confirmation)
scorecard --repo=github.com/<org>/<repo>
```

The `scripts/scorecard-local.sh` helper automates this alongside several other scanners. Run it during Phase 1 — most of the signals it produces belong here.

What to look for in the result:

- **Aggregate score above 7** is a meaningful positive signal. Below 5 is a meaningful negative one. Between is "look at the individual checks."
- **`Token-Permissions: 10`** — workflows scope their tokens; defense against the `pull_request_target` exfiltration pattern.
- **`Pinned-Dependencies: 8+`** — actions and deps pinned to SHAs/lockfiles; defense against tag-retargeting and registry compromise.
- **`Signed-Releases`** — releases are cryptographically signed (Sigstore/cosign). Maps to SLSA L2+.
- **`Branch-Protection`** — `main` requires reviews, status checks, can't be force-pushed.
- **`Code-Review`** — recent commits actually went through review.
- **`Dangerous-Workflow: 10`** — no `pull_request_target` with code checkout, no script-injectable contexts.
- **`SAST`** — CodeQL or Semgrep runs in CI.
- **`Vulnerabilities`** — no unpatched known-vuln deps right now.

A low score in any one check is a question to ask, not a disqualification. Walk the failing checks, decide if the answer makes sense for the project's stage and scope.

### OpenSSF Best Practices Badge

Separate from Scorecard. The OpenSSF Best Practices Badge (formerly CII Best Practices) is a *self-attested* checklist, with three tiers — passing, silver, gold. A badge in the README is a positive signal: maintainers have walked through ~70 questions about their own practices and committed to the answers publicly.

Look for the badge image or the badge URL pattern (`bestpractices.coreinfrastructure.org/projects/N`). Gold-tier projects are rare and significant — they require multiple developers, signed commits, structured release process. Silver and passing tiers are still meaningful.

### SLSA provenance signals

If the project publishes releases, check whether those releases include provenance metadata:

```bash
# List release assets — do you see anything matching these patterns?
gh release list --repo <org>/<repo>
gh release view <tag> --repo <org>/<repo> --json assets

# Indicators in asset names:
#   *.intoto.jsonl                 → SLSA provenance (in-toto attestation)
#   *.sig / *.cosign.bundle        → cosign signature
#   sbom.cdx.json / sbom.spdx.json → SBOM
#   checksums.txt                  → integrity manifest
```

Presence of `*.intoto.jsonl` means the project produces SLSA-style provenance. You can verify it against a downloaded artifact:

```bash
slsa-verifier verify-artifact <artifact> \
  --provenance-path <provenance.intoto.jsonl> \
  --source-uri github.com/<org>/<repo> \
  --source-tag <tag>
```

Successful verification is concrete evidence — not a vibe check — that the artifact corresponds to the source repo and tag claimed. See `references/release-engineering.md` for what the producer side of this looks like, which is also what a high-maturity project's CI is doing.

## 6. Git history smell test

```bash
git log --oneline -50
git log --pretty='%an <%ae>' | sort | uniq -c | sort -rn  # contributor commit counts
git log --all --pretty=format:'%aI %an %s' | grep -iE 'fix|hack|todo|xxx|do not merge' | head
```

You're looking for:

- Conventional commit messages, real PR-merge patterns, real review history (vs. a single squashed "initial commit" with 200k lines)
- Coherent author identities (not 30 commits from `dev@dev.com`)
- No alarming "added backdoor", "todo: remove debug eval" type messages

## 7. Phase 1 verdict shape

After running through all of the above, the verdict should fit one of:

1. **Looks legitimate, common security hygiene present.** Move to Phase 2 if there's reason to (production use, credentials, etc.); Phase 3 if the user is adopting.
2. **Looks legitimate but minimal hygiene** — e.g., young project, single maintainer, no lockfiles, no CI security posture. Not bad, but raise it explicitly. Phase 2 becomes more important here.
3. **Mixed signals.** Some things check out, some don't. Be specific about which is which. Recommend Phase 2 before adoption.
4. **Hard no.** Fake or compromised contributors, mismatched stated-vs-actual purpose, obvious malware patterns, license issues. Stop here, surface the specific findings, recommend the user not use it.

Don't paper over uncertainty. "I checked X and Y, both look fine; I haven't checked Z" is more useful than "looks safe" with no specifics.
