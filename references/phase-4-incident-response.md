# Phase 4 — Incident Response

Phases 1–3 cover deciding to adopt a dep, vetting it, and operating with it carefully over time. Phase 4 is what you do when something goes wrong despite all of that — because eventually it will. The relevant question isn't "could a dep we use turn malicious?" It's "how fast can we detect, contain, and recover when one does?"

This phase is for use *during* an incident, not before. The goal is to give you a sequenced response playbook so that when the alert fires Friday at 5 PM you have a runbook, not a panic.

Trigger this phase when any of:

- A scanner (`osv-scanner`, `trivy`, `npm audit`, `govulncheck`) reports a critical/high vulnerability in a dep you use.
- A maintainer of a dep you use posts a security advisory.
- A news report describes a compromised package, signed-key leak, or hostile maintainer takeover affecting an ecosystem you use.
- Your own monitoring (CI, telemetry, anomaly detection) flags something unusual that traces back to a dep.
- The Phase 1/2/3 review you just ran on an *upgrade* (not initial adoption) found something you don't like.

## The first 30 minutes — triage

Don't fix anything yet. The first job is to know what you're dealing with.

**Does this affect us?** Run your inventory. If you have an SBOM committed to the repo, this is a `grep`:

```bash
# CycloneDX SBOM
jq -r '.components[] | select(.name == "<package>") | "\(.name) \(.version)"' sbom.cdx.json

# SPDX SBOM
jq -r '.packages[] | select(.name == "<package>") | "\(.name) \(.versionInfo)"' sbom.spdx.json

# No SBOM? Use ecosystem tooling
go mod graph | grep <package>
npm ls <package>
pip show <package>
cargo tree --invert <package>
```

If the answer is "no, we don't use it" — document the check, the timestamp, the version range checked. Move on. The next time the question comes up about a different dep, having a paper trail of "we checked X on Y and confirmed not affected" matters.

If the answer is "yes" or "maybe" — proceed.

**What's the actual exposure?**

- *Severity*: not the CVSS score in the advisory, but **for your usage**. A library has many code paths; a vuln in one of them only matters if you call into it. "Critical RCE in `parseUntrustedXML`" is critical *if you parse untrusted XML*, otherwise it's noise.
- *Reach*: what runs this code? Production? CI only? Dev laptops? A function that's compiled in but never called? What credentials does that environment hold?
- *Time-of-introduction*: when did this dep first land in your tree? Is the affected version older than your earliest deploy? (For "compromised package" incidents, this is the most important question — if the bad version was published last week and you pinned three months ago, you're not affected by the compromise itself, only by whatever shipped before it that you didn't review.)

**Document the triage in writing**, immediately, even informally. A rolling Slack thread or an issue is fine. Two reasons: (1) the next person who joins the response shouldn't have to reconstruct what you've already checked; (2) the post-incident review is far more useful when you have timestamped reasoning instead of reconstructed memory.

## The next few hours — contain

Containment goals, in priority order: stop further damage, preserve evidence, restore service.

### Stop further damage

If the bad code is in a dep you ship to production, your options are roughly:

1. **Pin downward.** Move the dep to a known-good version *before* the compromise. Update lockfile. Redeploy. This is the right answer when there's a clean prior version available.
2. **Pin upward.** If a patched version exists, move to it. Same workflow. (Patched versions for active compromises sometimes drop within hours.)
3. **Vendor a fix.** Fork the dep, apply a patch, point your build at your fork. Use this when 1 and 2 aren't options and you can't wait. Plan to revert once upstream is fixed.
4. **Disable the affected feature.** If your code path that uses the vulnerable function is feature-flagged, flip the flag. Buys you time to do (1)–(3) properly.
5. **Remove the dep entirely.** Sometimes the right answer for small deps. Always the right answer eventually for deps that have a track record of incidents.

For npm specifically: `npm config set ignore-scripts true` globally on every machine that does `npm install` against the affected ecosystem until the situation is resolved. This single setting blocks the whole class of postinstall-script attacks; it has minor caveats (a few packages legitimately need scripts) but is the right default during an active incident.

For pip: `pip install --require-hashes` won't help during an active incident on a published package, but switching all CI to it for *new* deps is a cheap follow-on improvement.

### Preserve evidence

Before you nuke and replace, preserve enough of the bad state to actually understand what happened. Specifically:

- Keep a copy of the affected `node_modules/`, `vendor/`, `target/`, etc. somewhere read-only. Compressed tarball, separate machine, separate bucket.
- Capture the lockfile state at the moment of detection.
- Capture process/network logs from anywhere the bad code was running.
- For compromised-package incidents, save the malicious package itself before npm/PyPI yanks it — `npm pack <pkg>@<bad-version>` while you still can.

This sounds paranoid until the post-mortem, when "what did the bad code actually do?" is the question and you've thrown the only copy in the dumpster.

### Restore service

Roll forward, not back. A clean redeploy from a known-good lockfile is preferable to a partial rollback that leaves uncertain state in production. Verify the rollout actually used the new lockfile (`npm ci`, not `npm install`).

If the dep had access to credentials — API keys, signing keys, deployment tokens, customer data — **rotate them all**. Assume the bad code exfiltrated everything it could touch. The cost of rotation is small; the cost of "we thought they didn't grab it" is total.

## The next day — eradicate

Containment stops the bleeding; eradication makes sure you got all of it.

**Search for variants.** A compromise rarely affects exactly one package. Check:

- Other packages by the same author/maintainer
- Forks of the affected package
- Packages with similar names (typosquats often coexist with the original incident)
- The maintainer's other GitHub orgs

For each, decide independently whether you use them and whether they're suspect.

**Walk the dep tree for related risk.** Are there other packages in your tree maintained by people you can't identify, that haven't shipped in years, that have unusual patterns (e.g. only ever pre-release tags)? An incident is a good moment to clean up the dep tree more broadly.

**Re-run the methodology** — this skill — against any dep you reverted to or pinned forward to. Phase 1 + Phase 2 against the new version, not just the old. The patched version was rushed; it deserves the same scrutiny as a fresh adoption.

## The week after — recover and learn

**Re-establish baselines.** Your scanners may have been silent because the compromise was novel. Update them. Add detections for the specific IOCs (indicators of compromise) from this incident — domains the bad code reached, file paths it wrote, env vars it read. Wire them into your CI / runtime monitoring.

**Update the SBOM and SBOM history.** The question "did we ever ship the bad version?" should be answerable in seconds going forward.

**Re-evaluate the dep itself.** Is this maintainer still trustworthy? Has the project handled the incident well? Sometimes the right post-incident answer is to keep the dep; sometimes it's to migrate off. The right time to decide is now, while the incident is fresh — not "we'll think about it later," because later never comes.

**Post-mortem in writing**, even for solo developers. The format matters less than the content:

- What happened, in chronological order with timestamps?
- How was it detected? Could it have been detected earlier?
- What would have prevented it? (Not "be more careful" — concrete controls.)
- What was the blast radius? What credentials/data may have been exposed?
- What rotations / notifications still need to happen?
- What follow-on improvements are committed to (with owners and dates)?

Write it as if a future colleague is reading it cold. They probably will be.

## Pre-incident — what to put in place now

Most of what makes Phase 4 fast is set up *before* an incident:

- **Inventory.** SBOMs committed to the repo, regenerated on every release. Without this, "do we use X?" takes hours.
- **Pinned, lockfile-driven builds.** So that "redeploy with last week's lockfile" is a real option.
- **Scoped credentials per dep.** So that rotation is bounded — you rotate the dep's API key, not all your keys.
- **Monitoring that can detect anomalous behavior** in deps at runtime — outbound connections to unexpected destinations, file writes outside expected paths, unusual env-var reads. Lightweight EDR on dev/CI machines is a meaningful uplift.
- **Practiced rotation.** The first time you rotate any given credential class shouldn't be during an incident. Drill it once a quarter.
- **A list of who needs to be notified** when an incident happens — internal stakeholders, external customers if data was exposed, regulatory bodies if applicable. This list is much harder to assemble at 5 PM Friday than at 11 AM Tuesday.

The combination of these turns "supply-chain incident" from a multi-day fire drill into a routine Tuesday morning.

## Resources

- **OSV.dev** (`https://osv.dev`) — open vulnerability database, queryable by package and version. The data source under most modern scanners.
- **GitHub Security Advisories** — pre-CVE vulnerability disclosures from maintainers; often the earliest signal.
- **`npm audit fix`, `pip-audit --fix`, `cargo audit fix`** — automated patches when a clean upgrade exists.
- **Sigstore Rekor** (`https://rekor.sigstore.dev`) — transparency log; useful for verifying that an artifact's signature was actually issued by the claimed identity at the claimed time. Especially useful when "is this signing event real?" is in question.
- **Endor Labs, Snyk, Socket** — commercial supply-chain risk platforms. Worth evaluating if you have meaningful production exposure to OSS deps.
