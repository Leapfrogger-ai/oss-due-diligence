# Threat Modeling for OSS Reviews

The other references in this skill give you patterns to look for. This one gives you a way to *generate your own patterns* — so when the project type doesn't fit a pre-listed archetype, or when you want to be sure you haven't missed a category, you have a structured way to walk through the threat space.

Two frameworks worth knowing. Use both — they catch different things.

## STRIDE — for finding what could go wrong with the software itself

STRIDE was Microsoft's contribution to threat modeling and remains the simplest workable taxonomy. Six categories, one letter each. Walk the codebase asking "where in this code could each of these happen?"

| Letter | Threat | What it looks like in OSS review |
|---|---|---|
| **S** | Spoofing | Code that trusts identifiers without verifying — a webhook handler that doesn't validate signatures, an SSO callback that accepts assertions without checking the issuer, a protocol that doesn't authenticate the peer. |
| **T** | Tampering | Code that mutates data without integrity checks — log entries, config files, downloaded artifacts. Dependencies fetched without lockfiles. Releases without signatures. |
| **R** | Repudiation | No audit log, log tampering possible, actions taken without attribution. For agent harnesses: agent actions taken without recording who/what/when. |
| **I** | Information Disclosure | Secrets in logs, in error messages, in telemetry payloads, in URLs. Excessive permissions on credential files. Verbose error responses to network callers. |
| **D** | Denial of Service | Unbounded loops on attacker-controlled input, regex with catastrophic backtracking, allocation tied to message size, no rate limits on expensive operations. |
| **E** | Elevation of Privilege | A non-admin code path that shouldn't be able to reach an admin operation but does. Auth checks that can be bypassed by a flag, an env var, a header. Routes that forget to call the auth middleware. |

How to use it during a review: pick the highest-risk surfaces (network handlers, auth code, deserialization, file writes) and walk STRIDE for each. You're not trying to catalog every theoretical issue — you're checking that for each surface, the obvious failure mode in each category has either been handled or doesn't apply.

A small example. The wuphf review found a broker on `127.0.0.1:7890` with bearer-token auth. STRIDE walk:

- **S** — does it verify the token? Yes, in `withAuth` middleware on every protected route, with a test enforcing it. ✓
- **T** — token file written `0600`, generated from `crypto/rand`. ✓
- **R** — actions appear to be logged but I didn't trace this carefully; flag for follow-up.
- **I** — token file location is documented; no token leakage in URLs (uses Authorization header by default; query-param token only for SSE).
- **D** — there's a `rateLimitMiddleware`. Didn't check the limits.
- **E** — the `/web-token` endpoint serves the token to localhost without auth. Mitigated by validating both `RemoteAddr` AND `Host` header (DNS rebinding defense). ✓

That's STRIDE in 30 seconds, and it produced two follow-up items I wouldn't have caught from a checklist.

## MITRE ATT&CK for Software Supply Chain — for finding how an attacker would *get in*

STRIDE asks "what can go wrong with this code?" ATT&CK asks "what attack techniques would an adversary use to compromise this project?" Different question, different answers.

The relevant subset for OSS review is roughly the techniques under **Initial Access**, **Execution**, **Persistence**, and **Supply Chain Compromise** in MITRE's framework. Translated to concrete things to check:

### Initial access — how an attacker gets the malicious code into the project

- **Maintainer account compromise.** Has the maintainer's GitHub account been recently active from new locations, new devices? Are signed commits required? Is 2FA enforced on the org? (Checkable via OpenSSF Scorecard's `Branch-Protection` and the org's security settings.)
- **Pull request from a contributor whose account is suspicious or new.** Does the project require code review? Are bots merging things? (Scorecard's `Code-Review`.)
- **Typosquatted or recently-transferred dependency.** Did a direct or transitive dep change ownership recently? Does its name look like a near-miss for a popular package? (No automated check; manual cross-reference against registry data.)
- **Compromised CI secret.** Does CI use `pull_request_target` (forks can read secrets)? Are GH Actions pinned to SHAs? Is `permissions:` scoped? (Scorecard's `Token-Permissions`, `Dangerous-Workflow`.)

### Execution — how the malicious code runs once it's in

- **Install-time execution.** `postinstall` scripts in npm, `setup.py` in Python, `build.rs` in Rust, Gemfile bundler hooks. (Manually checked; the skill's `find-risky-patterns.sh` covers this.)
- **Runtime auto-loading.** Go `init()`, Python module-level code, `__init__.py`, `.pth` files, sitecustomize/usercustomize.
- **Build-system execution.** Makefile targets that run as part of "make test", custom build steps that fetch and execute remote content.

### Persistence — how the attacker stays in even after being noticed

- **Compromised release artifact.** Without signatures, an attacker who briefly compromises the release token can plant a backdoored binary that survives the maintainer regaining control. (Scorecard's `Signed-Releases`.)
- **Persistent C2 inside the project.** Hardcoded URLs that get reached at runtime; downloaded-then-executed content. (Manually checked; Phase 2's "remote-fetched content as code" pattern.)
- **Backdoored dependency.** A dep doing the right thing today, but with a maintainer who can ship anything to your `npm install` tomorrow. (Mitigated by lockfiles, scheduled scanning, `--require-hashes`.)

### Supply chain compromise — the techniques specifically targeting projects-that-feed-other-projects

This is the entire reason SLSA exists. The mitigations track to SLSA levels:

- **L1 (provenance exists)** — at least we know how this artifact was built
- **L2 (provenance signed)** — the provenance can't be forged by an attacker who only compromised the artifact
- **L3 (build platform isolates signing)** — even an attacker with build-config write access can't forge provenance

For consumers, the mitigation is: prefer dependencies that publish provenance, verify it, and reject artifacts whose provenance doesn't match.

## How to actually use these in a review

For most reviews, you don't need to do a formal threat model. Phase 1 + Phase 2 of this skill encode the patterns you'd find that way for the common archetypes.

But when the project doesn't fit an archetype, or when the stakes are high enough that you want to be sure, walk through both:

1. Identify the highest-risk surfaces (network handlers, auth, deserialization, dependency loading, file writes outside scratch dirs, anything that runs at install time).
2. For each surface, walk STRIDE and note any failures.
3. Walk the ATT&CK supply-chain subset against the project as a whole. For each technique, ask: is there a defense, or is this the user's problem to handle if they adopt?
4. Add anything you found that the existing Phase 1/Phase 2 patterns wouldn't have caught — those become *new* patterns to add to the methodology.

That last step is what keeps this skill alive. The patterns in Phase 2 are the patterns *we've found so far*. Threat modeling is how we find new ones.

## Pointers

- STRIDE: search "Microsoft Threat Modeling Tool STRIDE" — Microsoft's published guidance is the canonical short reference.
- MITRE ATT&CK for Software Supply Chain: <https://attack.mitre.org/> — the "Initial Access" tactic page is the most relevant entry point. There's also a dedicated supply-chain matrix maintained by various groups (search "MITRE ATT&CK supply chain compromise T1195").
- OWASP Threat Modeling Cheat Sheet — broader than STRIDE, useful for web-facing services specifically.

For applying these specifically to AI/agent systems, also see MITRE ATLAS (`https://atlas.mitre.org/`) — the ATT&CK-equivalent for ML systems. Useful when the OSS project under review is itself an ML/agent harness.
