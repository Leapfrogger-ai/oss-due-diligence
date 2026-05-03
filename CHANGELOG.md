# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.1.0] - 2026-05-03

Initial public release.

### Added

- Four-phase methodology: due diligence, adversarial red-team, operating
  posture, incident response (`references/phase-1` through `phase-4`).
- Cross-cutting references: STRIDE + MITRE ATT&CK threat modeling, SLSA +
  cosign + SBOM release engineering, archetype-specific threat models.
- Worked example: `examples/wuphf-review.md`.
- Helper scripts: `quick-survey.sh`, `find-risky-patterns.sh`,
  `check-deps.sh`, `scorecard-local.sh`.
- CI workflows: markdownlint, shellcheck, SKILL.md frontmatter validator
  (`lint.yml`); OpenSSF Scorecard self-scan (`scorecard.yml`).
- Release workflow with SLSA L3 provenance (`release.yml`).
- Documented branch-protection settings (`docs/BRANCH_PROTECTION.md`).
- CODEOWNERS, SECURITY.md, MIT LICENSE.

### Security

- All workflow actions pinned to full commit SHAs (the SLSA generator is
  pinned by tag — verifier requirement).
- Top-level `permissions: {}` with explicit per-job grants.
- No dangerous workflow triggers (`pull_request_target`, `workflow_run`,
  `repository_dispatch`).
- Dependabot configured for weekly action-SHA bumps.

[Unreleased]: https://github.com/Leapfrogger-ai/oss-due-diligence/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/Leapfrogger-ai/oss-due-diligence/releases/tag/v0.1.0
