# oss-due-diligence

[![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/Leapfrogger-ai/oss-due-diligence/badge)](https://scorecard.dev/viewer/?uri=github.com/Leapfrogger-ai/oss-due-diligence)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A Claude skill for technical due diligence, security threat assessment, and red-team review of open-source repositories and third-party dependencies.

## What it does

Encodes a four-phase methodology for assessing OSS projects:

1. **Phase 1 — Due diligence**: identity verification, license, code-quality posture, OpenSSF Scorecard signals, SLSA provenance signals, high-risk surface inventory.
2. **Phase 2 — Adversarial red-team**: targeted checks for phone-home, sleeper-cell triggers, hidden execution paths, supply-chain footholds, dangerous CI patterns, SAST findings, committed secrets, and verification of any signed releases.
3. **Phase 3 — Operating posture**: how to adopt, fork, sandbox, and maintain a third-party dependency over time. Leads with the four highest-leverage individual defenses.
4. **Phase 4 — Incident response**: what to do when a dep you've adopted goes wrong (CVE, maintainer compromise, runtime alert).

Plus two cross-cutting references:

- **Threat modeling** (STRIDE + MITRE ATT&CK) — how to generate checks for project types not pre-covered.
- **Release engineering** (SLSA, cosign, SBOMs) — both as positive signals to look for during review, and as recipes for the producer side when forking.

The methodology is general but archetype-aware (CLI tool, library, network service, agent harness, build plugin, browser/IDE extension all warrant different emphases).

## Installation

The skill is a self-contained directory and works in either of these locations:

**As a Claude skill** (general):

```text
~/.claude/skills/oss-due-diligence/
```

**Project-scoped Claude Code skill**:

```text
<your-project>/.claude/skills/oss-due-diligence/
```

Either way, drop the whole directory in. Claude will autoload `SKILL.md` when the description matches the user's request.

## Usage

Just ask. The skill triggers on phrases like:

- "Can you review this repo: <url>"
- "Is <package> safe to use?"
- "Red-team this dependency before I install it"
- "I want to fork this — what are the risks?"
- "Audit the supply chain of this project"

The skill is designed to be **iterative**. Use it once at adoption, then re-run it against the diff at each upstream sync — same methodology, narrower scope.

## What's in here

```text
oss-due-diligence/
├── SKILL.md                              ← entry point / router
├── README.md                             ← you are here
├── LICENSE                               ← MIT
├── SECURITY.md                           ← vulnerability disclosure policy
├── .gitignore
├── .markdownlint.json                    ← lint config
├── .github/
│   ├── CODEOWNERS                        ← required reviewers per path
│   ├── dependabot.yml                    ← weekly PR for action SHA bumps
│   └── workflows/
│       ├── lint.yml                      ← CI: markdown + shell + frontmatter
│       └── scorecard.yml                 ← OpenSSF Scorecard self-scan
├── docs/
│   └── BRANCH_PROTECTION.md              ← recommended branch settings
├── references/
│   ├── phase-1-due-diligence.md          ← identity, license, Scorecard signals
│   ├── phase-2-redteam.md                ← adversarial checks, SAST, signed releases
│   ├── phase-3-operating-posture.md      ← defensive practices for adoption
│   ├── phase-4-incident-response.md      ← what to do when something breaks
│   ├── threat-modeling.md                ← STRIDE + MITRE ATT&CK
│   ├── release-engineering.md            ← SLSA + cosign + SBOM (producer side)
│   └── threat-models.md                  ← per-archetype emphasis
├── examples/
│   └── wuphf-review.md                   ← worked example, full arc
└── scripts/
    ├── quick-survey.sh                   ← orientation: scope, history, manifests
    ├── find-risky-patterns.sh            ← grep recipes for Phase 2 patterns
    ├── check-deps.sh                     ← dependency hygiene per ecosystem
    └── scorecard-local.sh                ← runs Scorecard, gitleaks, osv-scanner, semgrep, trivy
```

The scripts are self-contained Bash, run inside a clone of the repo being reviewed:

```bash
git clone --depth 50 <repo-url> /tmp/<name>
cd /tmp/<name>
bash <skill-dir>/scripts/quick-survey.sh
bash <skill-dir>/scripts/find-risky-patterns.sh        # all categories
bash <skill-dir>/scripts/find-risky-patterns.sh supply # one category
bash <skill-dir>/scripts/check-deps.sh                 # report only
bash <skill-dir>/scripts/check-deps.sh --run           # also run installed scanners
bash <skill-dir>/scripts/scorecard-local.sh            # OpenSSF Scorecard + gitleaks + osv + semgrep + trivy
bash <skill-dir>/scripts/scorecard-local.sh --json out # also save raw output for review
```

## Design principles

A few things this skill enforces that are easy to forget:

- **Specificity over reassurance.** "I traced these N wires and here's what I found at each" beats "looks safe."
- **Honest acknowledgment of what wasn't checked.** No review can prove a binary won't ever do anything bad. Surface what was checked, not a verdict on what wasn't.
- **The user's threat model is theirs.** The same repo gets different answers depending on whether it's running on a dev laptop or shipping to production.
- **Adoption is not the end.** Phase 3's emphasis on continuous practices — re-scanning, watching upstream, re-running the methodology on diffs — is where most of the actual value is.

## Customization

If you maintain this skill for a team:

- Add organization-specific scanners or compliance checks to `scripts/check-deps.sh`.
- Add archetype-specific concerns to `references/threat-models.md` — e.g., a section for the kinds of services your team actually deploys.
- Add worked examples to `examples/` from your own reviews. The wuphf review is illustrative; your own examples will be more useful for your team.

## License

MIT — see [LICENSE](LICENSE). The methodology isn't novel; the encoding here is just a particular shape that's been useful. Use it however helps.

## CI

A `lint` workflow runs on every push and PR. It:

- Lints all markdown with `markdownlint-cli2` (config in `.markdownlint.json`).
- Runs `shellcheck` against everything in `scripts/`.
- Validates that `SKILL.md` has well-formed YAML frontmatter with `name` and a substantive `description` — this is the contract Claude relies on to autoload the skill, so it's worth a CI guard.

The workflow itself follows the practices the skill teaches: actions pinned to full commit SHAs (with the version tag in a comment), default `permissions: {}` with explicit per-job grants, no dangerous triggers (`pull_request_target`, `workflow_run`, `repository_dispatch`), and minimal third-party action dependencies.
