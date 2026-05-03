# Release Engineering & Provenance

This reference covers what the *producer* side of supply-chain security looks like — what you do when **you** ship something (a fork, an internal tool, the skill itself) so that *your* downstream users can verify what they got.

When you're reviewing third-party projects, this is also what you're looking for. A project that publishes signed provenance, an SBOM, and reproducible builds gives you something concrete to verify. A project that publishes a tarball with no signature, no provenance, no checksums is asking you to trust their release token, their CI runner, their dependency graph, and the rest, all at once.

The progression below is **incremental**. Each step is independently valuable. Don't skip ahead — if you can't reliably do L1, doing L3 imperfectly is worse than doing L1 well.

## SLSA Level 1 — Generate provenance

The minimum useful claim: "this artifact was built from this commit by this workflow." It's metadata that says who built what, when, and how.

For a GitHub Actions release, this is one extra step in your release workflow:

```yaml
# .github/workflows/release.yml
name: release

on:
  push:
    tags: ['v*']

permissions: {}

jobs:
  build:
    runs-on: ubuntu-latest
    permissions:
      contents: read
    outputs:
      digest: ${{ steps.hash.outputs.digest }}
    steps:
      - uses: actions/checkout@<full-sha>  # v4 or current
      - name: Build artifact
        run: |
          # Whatever your build command is — go build, npm pack, cargo build, tar -czf, etc.
          ./build.sh
      - name: Compute artifact digest
        id: hash
        run: |
          # GoReleaser-style: emit `<sha256>  <filename>` per artifact
          (cd dist && sha256sum *.tar.gz) > checksums.txt
          # Encode the digest set for the provenance generator
          echo "digest=$(base64 -w0 < checksums.txt)" >> "$GITHUB_OUTPUT"
      - uses: actions/upload-artifact@<full-sha>
        with:
          name: dist
          path: dist/
```

That gives you the artifact and a checksums file. Publishing the checksums.txt with the release is already a meaningful step — consumers can verify integrity of what they downloaded.

## SLSA Level 2 — Sign the provenance

The L1 metadata is only useful if it can't be forged. L2 adds a signature, produced by a hosted build platform (GitHub Actions counts), so that the consumer can verify the provenance came from a real build, not from someone with access to the release tarball.

The cheap, reliable way: use the official **slsa-github-generator**. It's a reusable workflow maintained by the SLSA project that takes your artifact digests and emits a signed provenance attestation.

```yaml
  provenance:
    needs: build
    permissions:
      actions: read       # to read workflow info
      id-token: write     # for OIDC keyless signing via Sigstore
      contents: write     # to upload provenance to release
    uses: slsa-framework/slsa-github-generator/.github/workflows/generator_generic_slsa3.yml@<sha>
    with:
      base64-subjects: ${{ needs.build.outputs.digest }}
      provenance-name: provenance.intoto.jsonl
      upload-assets: true   # attach to GitHub Release
```

This pins the generator to a SHA, uses GitHub's OIDC for keyless signing (no private keys for you to manage), and writes an `in-toto` provenance attestation as a release asset. Consumers verify with `slsa-verifier`:

```bash
slsa-verifier verify-artifact \
  --provenance-path provenance.intoto.jsonl \
  --source-uri github.com/<org>/<repo> \
  --source-tag v1.2.3 \
  <artifact>
```

If the artifact was tampered with, or the source repo doesn't match, or the tag doesn't match — verification fails. That's the property L2 buys you.

## Independent artifact signing with cosign

Provenance signs the *claim about how the artifact was built*. For some artifacts you also want to sign the *artifact itself* — particularly container images, where downstream tooling (Kubernetes admission controllers, Binary Authorization) is keyed on image signatures.

Sigstore's `cosign` is the standard tool. Keyless mode (using GitHub's OIDC, same as SLSA generator) means no key management:

```bash
# Sign a binary blob
cosign sign-blob --bundle wuphf.bundle ./dist/wuphf-linux-amd64

# Verify (consumer side)
cosign verify-blob \
  --bundle wuphf.bundle \
  --certificate-identity-regexp 'https://github.com/<org>/<repo>/.*' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  ./dist/wuphf-linux-amd64
```

For container images, swap `sign-blob` for `sign` and pass an image reference. Same OIDC flow.

## SLSA Level 3 — Hardened build environment

L3 says the build platform isolates signing material from user-controlled steps. In practice for most teams, "use a SLSA L3 builder" means using one of the hardened reusable workflows the SLSA project publishes (`generator_generic_slsa3.yml`, `builder_go_slsa3.yml`, `builder_docker-based_slsa3.yml`). These are designed so that even an attacker with write access to your repo's build configuration can't forge provenance — the signing happens in an isolated job they can't influence.

For most projects, "use the L3 generator instead of the generic one" is a near-zero-effort upgrade. The check is whether the workflow you imported is one of the L3-marked ones in `slsa-framework/slsa-github-generator`.

L3 is the highest level most non-Google teams will reach. SLSA v1.0 dropped the original L4 (hermetic, reproducible builds) into "recommended practice" rather than a requirement, because hermetic-build infrastructure is a major investment for most teams.

## SBOM — the parts list

A Software Bill of Materials is the answer to "what's actually inside this artifact?" It's a structured manifest of every dependency, transitive included. Two formats: SPDX (Linux Foundation) and CycloneDX (OWASP). Use either; tooling supports both.

The fastest path:

```bash
# Anchore's syft: produces SBOMs in many formats from many input types
syft . -o cyclonedx-json=sbom.cdx.json -o spdx-json=sbom.spdx.json

# Trivy can also produce CycloneDX SBOMs as a byproduct of scanning
trivy fs --format cyclonedx --output sbom.cdx.json .
```

Wire one of these into your release workflow and attach the output as a release asset:

```yaml
  sbom:
    needs: build
    runs-on: ubuntu-latest
    permissions:
      contents: write
    steps:
      - uses: actions/checkout@<full-sha>
      - uses: anchore/sbom-action@<full-sha>
        with:
          format: cyclonedx-json
          output-file: sbom.cdx.json
      - name: Upload SBOM to release
        env:
          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}
          TAG: ${{ github.ref_name }}
        run: gh release upload "$TAG" sbom.cdx.json
```

Why bother: when a CVE drops on Friday, the question "do we use this?" should take 30 seconds, not 30 hours. With committed SBOMs, you `grep` your release artifacts. Without, you re-walk every dep tree of every release you've shipped.

## Reproducible builds

The aspirational property: same source + same build environment → bit-identical output, byte for byte. When you have it, two parties can independently verify a published artifact corresponds to the published source.

Most projects don't get there fully — timestamps, build paths, embedded version strings, parallel-build nondeterminism all interfere. But you can get *close enough to be useful*:

- Pin the build toolchain (`go.mod`'s `go 1.23.x` directive, `package.json`'s `engines.node`, `rust-toolchain.toml`).
- Set `SOURCE_DATE_EPOCH` to a deterministic value (commit timestamp).
- Strip embedded paths (`-trimpath` for Go, `--remap-path-prefix` for Rust).
- Avoid embedding "build host" metadata into binaries.

The reproducible-builds.org project has language-specific guidance. For most projects, reaching ~90% reproducibility is realistic and useful.

## Putting it together — a hardened release workflow

This is what a complete, opinionated release workflow looks like. Adapt freely; the shape matters more than the specifics.

```yaml
name: release

on:
  push:
    tags: ['v*']

permissions: {}

jobs:
  build:
    runs-on: ubuntu-latest
    permissions:
      contents: read
    outputs:
      digest: ${{ steps.hash.outputs.digest }}
    steps:
      - uses: actions/checkout@<sha>
        with:
          fetch-depth: 0  # for SOURCE_DATE_EPOCH
      - name: Set deterministic timestamp
        run: echo "SOURCE_DATE_EPOCH=$(git log -1 --pretty=%ct)" >> "$GITHUB_ENV"
      - name: Build
        run: ./build.sh
      - name: Compute digests
        id: hash
        run: |
          (cd dist && sha256sum *) > checksums.txt
          echo "digest=$(base64 -w0 < checksums.txt)" >> "$GITHUB_OUTPUT"
      - uses: actions/upload-artifact@<sha>
        with: { name: dist, path: dist/ }

  provenance:
    needs: build
    permissions:
      actions: read
      id-token: write
      contents: write
    uses: slsa-framework/slsa-github-generator/.github/workflows/generator_generic_slsa3.yml@<sha>
    with:
      base64-subjects: ${{ needs.build.outputs.digest }}
      upload-assets: true

  sbom:
    needs: build
    runs-on: ubuntu-latest
    permissions:
      contents: write
    steps:
      - uses: actions/checkout@<sha>
      - uses: anchore/sbom-action@<sha>
        with: { format: cyclonedx-json, output-file: sbom.cdx.json }
      - run: gh release upload "${{ github.ref_name }}" sbom.cdx.json
        env: { GH_TOKEN: "${{ secrets.GITHUB_TOKEN }}" }

  publish:
    needs: [build, provenance, sbom]
    runs-on: ubuntu-latest
    permissions:
      contents: write
    steps:
      - uses: actions/download-artifact@<sha>
        with: { name: dist, path: dist/ }
      - name: Sign artifacts with cosign
        env: { COSIGN_EXPERIMENTAL: "1" }
        run: |
          for f in dist/*; do
            cosign sign-blob --yes --bundle "${f}.cosign.bundle" "$f"
          done
      - name: Upload signed artifacts to release
        env: { GH_TOKEN: "${{ secrets.GITHUB_TOKEN }}" }
        run: gh release upload "${{ github.ref_name }}" dist/*
```

This produces, for each release: signed artifacts, signed SLSA L3 provenance, and a CycloneDX SBOM. A consumer can verify all three independently, and the verification doesn't trust your release token, your repo settings, or your CI configuration — only the OIDC issuer, which is GitHub itself.

## What this looks like during a review

When reviewing a third-party project, "do they do this?" is one of the cleaner positive signals you can find. Concrete things to look for in their release page or workflow files:

- Are there `.intoto.jsonl` or similar provenance files attached to releases? → SLSA L1+
- Are the provenance files signed (verifiable with `slsa-verifier`)? → SLSA L2+
- Is the workflow that produced them one of the SLSA L3 generators? → SLSA L3
- Are individual artifacts also signed (`.sig`, `.cosign.bundle`)? → cosign
- Is there an SBOM published with releases? → SBOM
- Is the release workflow itself in the repo, with pinned action SHAs and `permissions: {}`? → solid CI hygiene

The absence of any of these isn't disqualifying — most OSS projects today still ship with none. But the *presence* is a meaningful positive signal that the maintainers have invested in supply-chain integrity for their downstream users. A project that ships SLSA L3 provenance and an SBOM is one you can adopt with materially less risk than one that ships a tarball and a checksum.
