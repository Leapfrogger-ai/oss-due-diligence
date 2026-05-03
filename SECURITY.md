# Security Policy

This repository contains a Claude skill for OSS due diligence and security review. The skill itself is documentation and Bash scripts — not a runtime service — so the security surface is narrow. Still, if you find anything that warrants disclosure, this document tells you how.

## Reporting a vulnerability

**Do not open a public GitHub issue for security findings.**

Use one of:

- GitHub's private vulnerability reporting: <https://github.com/Leapfrogger-ai/oss-due-diligence/security/advisories/new>
- Email a maintainer (see CODEOWNERS for current owners).

Please include:

- A description of the issue and where in the repo it appears.
- Steps to reproduce, if applicable.
- Your assessment of impact — what could go wrong, who could it affect.
- Any suggested fix, if you have one.

We aim to acknowledge reports within 5 business days and provide a substantive response within 14 days. We may take longer for complex findings; we will keep you informed.

## What we consider in scope

- **Scripts in `scripts/`** — shell injection, command injection, unsafe handling of input or paths, anything that could harm a user running the script against a repository under their control.
- **CI workflows in `.github/workflows/`** — anything that could exfiltrate secrets, run untrusted code with elevated permissions, or weaken the security posture of repositories that adopt this workflow as a template.
- **Methodology guidance in `references/`** — recommendations that, if followed, would *reduce* security rather than improve it. False guidance is a security issue here.
- **Skill itself loading into Claude** — content in SKILL.md or referenced files designed to manipulate Claude's behavior in ways that harm a user running the skill.

## What we consider out of scope

- Findings that depend on the user explicitly running this skill against a repository they control as an attacker.
- The skill's failure to detect a particular novel attack pattern. (Patterns are best-effort; missed detections are bug reports, not security issues.)
- Issues in third-party tools the skill recommends (e.g., `osv-scanner`, `gitleaks`, `semgrep`) — report those upstream.

## What we do on receipt

1. Acknowledge the report.
2. Reproduce and assess impact.
3. Develop a fix on a private branch.
4. Coordinate disclosure timing with the reporter.
5. Issue a fix, publish a security advisory if warranted, credit the reporter (or maintain anonymity if requested).

## Hall of fame

We're happy to credit reporters publicly with their permission. Add yourself here in your fix PR if you'd like recognition.

(empty for now — be the first!)
