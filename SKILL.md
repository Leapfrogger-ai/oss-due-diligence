---
name: oss-due-diligence
description: Technical due diligence, security threat assessment, and red-team review of open-source repositories and third-party dependencies. Use this skill whenever a user asks to "review", "assess", "vet", "audit", "red-team", or "check the safety of" a repo, package, library, dependency, or upstream project — even casually phrased ("is this repo safe to use?", "should I trust this package?", "look this over before I install it"). Also use when a user is deciding whether to fork, build on, or pull in any third-party code, when evaluating supply-chain risk, or when establishing an ongoing process for tracking upstream changes. Trigger this skill rather than answering from general impressions of the repo's README — the methodology requires actually inspecting code, contributors, CI, dependencies, and runtime behavior.
---

# OSS Due Diligence & Red-Team Review

A structured methodology for assessing open-source repositories: who built it, what the code actually does, what it phones home to, what the supply-chain surface looks like, and how to work with it defensively over time.

This skill exists because reading a README and forming an impression is not due diligence. A repo can be polished, well-written, and signed by a real company, and still have a dependency that does something you don't want — or a postinstall script, or a CI workflow, or an env-gated code path that the README never mentioned. The methodology below is what's needed to actually *know*, vs. *feel like you know*.

The work happens in three phases. They are ordered: each builds on what the last one found, and the user's level of concern at the end of one phase determines how deep to go in the next. Don't skip ahead — but don't run all three in full if Phase 1 already produced a clear signal.

## When to use which phase

**Phase 1 — General due diligence** (`references/phase-1-due-diligence.md`)
The default starting point. Triggered by: "is this repo safe", "review this project", "should I use X", "check this out before I install it". Establishes who's behind it, whether it's what it claims to be, code quality posture, obvious safety/security signals. Sufficient on its own for low-stakes tools the user runs in a sandbox.

**Phase 2 — Adversarial red-team** (`references/phase-2-redteam.md`)
Triggered by: "red-team this", "look harder", "any backdoors", "phone-home", "sleeper cell", "supply-chain attacks", or whenever the repo will get production credentials, run on real user data, or be embedded in something the user ships. Goes looking for the specific shapes of bad behavior — not a vibe check.

**Phase 3 — Defensive operating posture** (`references/phase-3-operating-posture.md`)
Triggered by: "I'm going to fork this", "we want to build on this", "how do we use this safely", "how do we keep watching this over time". This is forward-looking — the methodology for *living with* a third-party dependency, not just deciding whether to adopt it once.

A worked end-to-end example covering all three phases is in `examples/wuphf-review.md`.

## How to run the assessment

### Step 0 — Establish what you're looking at

Before any of the phases, get oriented. Don't just `web_fetch` the README — clone the repo (or at least scan the file tree) so you can grep the actual code, not the marketing copy.

```bash
# Use shallow clone for speed; deepen only if git history matters
git clone --depth 50 <repo-url> /tmp/<reponame>
cd /tmp/<reponame>
```

Note three things up front:

- **Stated purpose** (from README) vs. **actual size and scope** (from `find . -type f`, `wc -l`, language breakdown). README minimalism with a 200k-line codebase is a flag — not necessarily bad, but worth a closer read.
- **Project age and activity** — `git log --oneline | wc -l`, first commit date, last commit date, release tags. A 14-commit `v0.1.0` is a different risk profile than a 5,000-commit project at v3.2.
- **What kind of thing it is** — a CLI tool, a library, an agent harness, a network service, a build plugin. Threat model differs.

### Step 1 — Run Phase 1

Always. Read `references/phase-1-due-diligence.md` and walk through it. The output is a structured assessment covering: identity verification of contributors and org, license, code-quality signals, the high-risk surfaces (network endpoints, subprocess execution, secret handling), and a preliminary verdict.

If Phase 1 already produces a hard "no" (unverified org, suspicious contributors, clearly hostile code), stop and tell the user. Don't go through the motions of Phase 2 to be thorough — you've already answered the question.

### Step 2 — Run Phase 2 if warranted

Run it if any of these hold:

- The user explicitly asked for red-teaming, or used adversarial language ("backdoor", "phone-home", "sleeper", "look harder").
- The tool will be given real credentials, real user data, or production access.
- The user is considering forking it, depending on it, or shipping it.
- Phase 1 produced "looks fine but…" — i.e., low-confidence okay.

Read `references/phase-2-redteam.md` and walk through it. The output extends the Phase 1 assessment with the specific adversarial checks: hidden execution paths, time/env triggers, supply-chain footholds, dangerous CI patterns. Be specific about what was checked and what was found — vague reassurance ("I didn't see anything bad") is not useful; the user needs to know which wires you actually traced.

### Step 3 — Provide Phase 3 if the user is going to use it

If the user has decided (or is deciding) to actually adopt the project — fork, depend on, build with — give them the operating posture from `references/phase-3-operating-posture.md`. This is the part that's easy to skip and the part that pays off most. A clean Phase 1 + 2 result tells you the repo is okay *today*; Phase 3 is how you stay okay as the repo evolves and as your own usage grows.

## Output format

Structure the final response as a short verdict line, then the evidence. Don't bury the answer.

```text
# Verdict
[One sentence — "looks legitimate", "concerning, see below", "do not use", etc.]

# [Phase 1 sections that apply]

# [Phase 2 sections, if Phase 2 was run]

# [Phase 3 guidance, if the user is adopting]
```

The verdict should match the evidence, not soften it. If the methodology surfaced something concerning, lead with that. If everything looked clean, say so directly — don't manufacture caveats to seem cautious.

## Iterative use

This skill is also for *re-running* against a repo you already adopted. When upstream releases a new version, the user has a fork they're maintaining, or someone bumps a dependency in a PR — the same methodology applies, scoped to the diff. Phase 1 becomes "did the contributor list change, did the license change, did anything weird get added", Phase 2 becomes "does the diff add any of the patterns we look for", Phase 3 becomes "do our defenses still hold for the new surface area". The `scripts/` directory has helpers you can run against any checkout.

## Honesty in assessment

A few rules that matter more than they sound like they do:

- **Don't fabricate findings to seem thorough.** If you didn't find anything, say that — and say specifically what you looked for. False findings train the user to trust your output less.
- **Don't soften clean results.** If the repo is well-built and security-conscious, say so. Performative caution is just noise.
- **Don't certify what you didn't check.** "I traced the postinstall and it does X" is an honest statement. "The repo is safe" is not, because you can't actually prove that. The phrasing should always be: here's what I checked, here's what I found, here's what that implies for your decision.
- **The user's threat model is theirs, not yours.** "Safe to use on my dev laptop" and "safe to deploy as part of our payment processor" have different answers for the same repo. Surface the evidence; let the user weigh it for their context.

## Tools and resources

- `references/phase-1-due-diligence.md` — full Phase 1 checklist with grep patterns and what to look for.
- `references/phase-2-redteam.md` — Phase 2 adversarial checks; the specific shapes of bad behavior to search for.
- `references/phase-3-operating-posture.md` — Phase 3 defensive practices for adopting and maintaining third-party code.
- `references/threat-models.md` — common archetypes (CLI tool, agent harness, library, web service) and how the methodology adapts.
- `examples/wuphf-review.md` — full worked example showing all three phases against a real repo.
- `scripts/quick-survey.sh` — first-pass scan of a clone (file tree, sizes, lang breakdown, contributor count).
- `scripts/find-risky-patterns.sh` — grep recipes for the specific patterns Phase 2 looks for.
- `scripts/check-deps.sh` — dependency hygiene checks (Go, npm, Python, generic).
