# Recommended Branch Protection Settings

This document captures the branch protection settings we recommend for this repository, and for any repo that adopts the practices this skill teaches. These can't be set in code (they're GitHub repo settings, not workflow files), so we document them here so a maintainer can apply them by hand and verify them later.

These settings are also what a reviewer should expect to see when assessing a third-party project's security posture.

## Where to apply

GitHub web UI: **Settings → Branches → Add branch protection rule** (or **Settings → Rules → Rulesets** for newer repo-rules-based protections).

Or via `gh api`:

```bash
gh api -X PUT \
  "/repos/<owner>/<repo>/branches/main/protection" \
  -F required_status_checks.strict=true \
  -F required_pull_request_reviews.required_approving_review_count=1 \
  -F enforce_admins=true \
  -F allow_force_pushes=false \
  -F allow_deletions=false
```

## Settings for `main` (the default branch)

| Setting | Value | Why |
|---|---|---|
| **Require a pull request before merging** | ✅ on | All changes go through PR — no direct commits to `main`. |
| **Require approvals** | 1 minimum (2 for high-stakes repos) | This is the load-bearing two-person review control. |
| **Dismiss stale reviews on new commits** | ✅ on | Forces re-review after substantive changes. |
| **Require review from Code Owners** | ✅ on | Combined with `.github/CODEOWNERS`, ensures path-specific expertise. |
| **Require approval of the most recent reviewable push** | ✅ on | Prevents the "review one commit, sneak in another" pattern. |
| **Require status checks to pass before merging** | ✅ on | CI must be green. |
| **Required checks** | `lint / markdown`, `lint / shell`, `lint / skill-frontmatter`, `scorecard / analysis` | These are the gates we trust. |
| **Require branches to be up to date before merging** | ✅ on | Prevents merging stale branches that haven't been re-tested against `main`. |
| **Require conversation resolution before merging** | ✅ on | All review threads must be resolved. |
| **Require signed commits** | ✅ on | Cryptographic attestation of authorship. |
| **Require linear history** | ✅ on | No merge commits — only squash or rebase. Cleaner history, easier review. |
| **Require deployments to succeed** | n/a here | Use if applicable to your fork. |
| **Lock branch** | ❌ off | Branch should accept PRs. |
| **Do not allow bypassing the above settings** | ✅ on | Apply rules to administrators too. This is the setting that prevents the "5pm Friday emergency bypass" pattern. |
| **Restrict who can push to matching branches** | optional | If you have a small maintainer set, list them. Otherwise leave open and rely on the PR requirement. |
| **Allow force pushes** | ❌ off | Mutating history on `main` would invalidate the audit trail. |
| **Allow deletions** | ❌ off | Self-explanatory. |

## Settings for release tags

If you cut releases (`v*` tags), protect them too:

```bash
# Tag protection — prevents tag mutation (replay attacks against
# downstream consumers who pinned to that tag).
gh api -X POST \
  "/repos/<owner>/<repo>/tags/protection" \
  -F pattern='v*'
```

## How to verify the settings are in place

```bash
# Show current branch protection settings
gh api "/repos/<owner>/<repo>/branches/main/protection" | jq

# Confirm signed-commit requirement specifically
gh api "/repos/<owner>/<repo>/branches/main/protection/required_signatures" | jq
```

If you're reviewing a *third-party* repo (not your own), you can read most of these settings without admin access via the public GitHub API. OpenSSF Scorecard's `Branch-Protection` check produces a 0–10 score from exactly this data.

## Why this matters

The Amazon Kiro outages in late 2025 / early 2026 happened specifically because the two-person review gate was bypassed for AI-generated code commits. The fix wasn't a new gate — it was reinstating the existing one without exception. Branch protection is only as strong as the "no bypass" setting; without it, the rule is advisory.

The settings above are conservative defaults. Adjust to your team's actual risk tolerance. But if you're going to deviate, deviate consciously — write down what you turned off and why, so the next person to inherit the repo (which might be you, six months from now) understands the reasoning.
