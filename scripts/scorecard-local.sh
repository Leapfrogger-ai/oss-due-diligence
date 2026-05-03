#!/usr/bin/env bash
# scorecard-local.sh — run automated security scanners locally against a clone.
#
# This is the automated counterpart to find-risky-patterns.sh. Where that
# script greps for patterns Phase 2 cares about, this one runs the actual
# industry-standard tools — OpenSSF Scorecard, gitleaks, osv-scanner, semgrep
# — and prints a consolidated summary.
#
# None of the underlying tools are required. The script detects what's
# installed and runs only those. For each that's missing, it prints the
# install command. The intent is "use what you have, install more as you
# need it" — not a hard prerequisite list.
#
# Usage:
#   cd /path/to/cloned/repo
#   bash scorecard-local.sh
#
# Optional flags:
#   --fast      skip slow scanners (semgrep, full osv recursive scan)
#   --json DIR  also write each tool's raw output to DIR/<tool>.json
#
# Exit code: 0 if all available tools pass with no high/critical findings;
#            non-zero if any tool reports high/critical findings.

set -eu

FAST=0
JSON_DIR=""
while [ $# -gt 0 ]; do
  case "$1" in
    --fast) FAST=1; shift ;;
    --json) JSON_DIR="$2"; shift 2 ;;
    -h|--help)
      sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "Unknown flag: $1" >&2
      exit 2
      ;;
  esac
done

if [ -n "$JSON_DIR" ]; then
  mkdir -p "$JSON_DIR"
fi

hr() { printf '\n%s\n' '======================================================================'; }
section() { hr; echo "[ $1 ]"; hr; }
tool_missing() {
  printf '  ! %s not installed.\n' "$1"
  printf '    install: %s\n' "$2"
}

OVERALL_EXIT=0
mark_finding() { OVERALL_EXIT=1; }

# ---------- 1. OpenSSF Scorecard ----------
section "OpenSSF Scorecard"
if command -v scorecard >/dev/null 2>&1; then
  if [ -d .git ]; then
    repo_url=$(git config --get remote.origin.url 2>/dev/null || echo "")
    if [ -n "$repo_url" ]; then
      # Strip .git suffix and convert ssh URLs to https form for scorecard
      repo_url="${repo_url%.git}"
      repo_url="${repo_url#git@github.com:}"
      repo_url="${repo_url#https://github.com/}"
      echo "Running scorecard against github.com/${repo_url}..."
      out_args=""
      if [ -n "$JSON_DIR" ]; then
        out_args="--format=json"
      fi
      # GITHUB_AUTH_TOKEN is required to avoid api rate limits
      if [ -z "${GITHUB_AUTH_TOKEN:-}${GITHUB_TOKEN:-}${GH_TOKEN:-}" ]; then
        echo "  ! No GITHUB_AUTH_TOKEN / GITHUB_TOKEN / GH_TOKEN set."
        echo "    Scorecard will hit rate limits; export a token (only public_repo scope needed):"
        echo "      export GITHUB_AUTH_TOKEN=ghp_..."
      else
        if [ -n "$JSON_DIR" ]; then
          scorecard --repo="github.com/${repo_url}" $out_args > "$JSON_DIR/scorecard.json" 2>&1 \
            && echo "  saved $JSON_DIR/scorecard.json" \
            || { echo "  scorecard failed (see $JSON_DIR/scorecard.json)"; mark_finding; }
        else
          scorecard --repo="github.com/${repo_url}" 2>&1 | head -80 || mark_finding
        fi
      fi
    else
      echo "  ! No 'origin' remote configured; scorecard needs a github.com URL."
    fi
  else
    echo "  ! Not a git checkout."
  fi
else
  tool_missing "scorecard" "go install github.com/ossf/scorecard/v5@latest  (or: brew install scorecard)"
fi

# ---------- 2. gitleaks (committed secrets in git history) ----------
section "gitleaks (secrets in git history)"
if command -v gitleaks >/dev/null 2>&1; then
  if [ -n "$JSON_DIR" ]; then
    if gitleaks detect --no-banner --redact --report-format=json --report-path="$JSON_DIR/gitleaks.json" 2>&1; then
      echo "  no leaks found"
    else
      echo "  ! gitleaks found potential secrets — see $JSON_DIR/gitleaks.json"
      mark_finding
    fi
  else
    if gitleaks detect --no-banner --redact 2>&1; then
      echo "  no leaks found"
    else
      echo "  ! gitleaks found potential secrets (re-run with --json DIR for full report)"
      mark_finding
    fi
  fi
else
  tool_missing "gitleaks" "brew install gitleaks  (or: https://github.com/gitleaks/gitleaks/releases)"
fi

# ---------- 3. osv-scanner (multi-ecosystem vulnerability scan) ----------
section "osv-scanner (vulnerable dependencies)"
if command -v osv-scanner >/dev/null 2>&1; then
  args="--recursive ."
  if [ "$FAST" -eq 1 ]; then args="."; fi
  if [ -n "$JSON_DIR" ]; then
    if osv-scanner --format=json $args > "$JSON_DIR/osv.json" 2>/dev/null; then
      echo "  no vulnerabilities found"
    else
      # osv-scanner exits non-zero when vulns are found; that's the signal
      # we want to surface. Read the JSON to count.
      if command -v jq >/dev/null 2>&1; then
        count=$(jq '[.results[].packages[].vulnerabilities[]] | length' "$JSON_DIR/osv.json" 2>/dev/null || echo "?")
        echo "  ! osv-scanner found $count vulnerable dependency record(s) — see $JSON_DIR/osv.json"
      else
        echo "  ! osv-scanner found vulnerabilities — see $JSON_DIR/osv.json"
      fi
      mark_finding
    fi
  else
    osv-scanner $args 2>&1 | tail -40 || mark_finding
  fi
else
  tool_missing "osv-scanner" "go install github.com/google/osv-scanner/cmd/osv-scanner@v2  (or: brew install osv-scanner)"
fi

# ---------- 4. semgrep (SAST) ----------
section "semgrep (static analysis)"
if [ "$FAST" -eq 1 ]; then
  echo "  (skipped — --fast)"
elif command -v semgrep >/dev/null 2>&1; then
  if [ -n "$JSON_DIR" ]; then
    if semgrep --config=auto --quiet --json -o "$JSON_DIR/semgrep.json" . 2>/dev/null; then
      if command -v jq >/dev/null 2>&1; then
        n_high=$(jq '[.results[] | select(.extra.severity == "ERROR" or .extra.severity == "HIGH")] | length' "$JSON_DIR/semgrep.json" 2>/dev/null || echo "?")
        n_med=$(jq '[.results[] | select(.extra.severity == "WARNING" or .extra.severity == "MEDIUM")] | length' "$JSON_DIR/semgrep.json" 2>/dev/null || echo "?")
        printf '  semgrep: %s high/error, %s medium/warning. Full report: %s/semgrep.json\n' "$n_high" "$n_med" "$JSON_DIR"
        if [ "$n_high" != "?" ] && [ "$n_high" -gt 0 ] 2>/dev/null; then mark_finding; fi
      else
        echo "  semgrep complete; install jq for severity counts. Report: $JSON_DIR/semgrep.json"
      fi
    fi
  else
    semgrep --config=auto --quiet . 2>&1 | tail -40 || mark_finding
  fi
else
  tool_missing "semgrep" "pip install semgrep  (or: brew install semgrep)"
fi

# ---------- 5. trivy (multi-purpose; vuln + misconfig + secret) ----------
section "trivy (vulnerabilities + misconfig + secrets)"
if command -v trivy >/dev/null 2>&1; then
  if [ -n "$JSON_DIR" ]; then
    trivy fs --quiet --scanners vuln,secret,misconfig --format json --output "$JSON_DIR/trivy.json" . 2>/dev/null \
      && echo "  saved $JSON_DIR/trivy.json"
    if command -v jq >/dev/null 2>&1 && [ -f "$JSON_DIR/trivy.json" ]; then
      crit=$(jq '[.Results[]?.Vulnerabilities[]? | select(.Severity == "CRITICAL")] | length' "$JSON_DIR/trivy.json" 2>/dev/null || echo "0")
      high=$(jq '[.Results[]?.Vulnerabilities[]? | select(.Severity == "HIGH")] | length' "$JSON_DIR/trivy.json" 2>/dev/null || echo "0")
      printf '  trivy vuln: %s critical, %s high\n' "$crit" "$high"
      if [ "$crit" -gt 0 ] 2>/dev/null || [ "$high" -gt 0 ] 2>/dev/null; then mark_finding; fi
    fi
  else
    trivy fs --quiet --scanners vuln,secret,misconfig --severity HIGH,CRITICAL . 2>&1 | tail -30 || mark_finding
  fi
else
  tool_missing "trivy" "brew install trivy  (or: https://aquasecurity.github.io/trivy/latest/getting-started/installation/)"
fi

# ---------- 6. SBOM generation hint ----------
section "SBOM"
if command -v syft >/dev/null 2>&1; then
  if [ -n "$JSON_DIR" ]; then
    syft . -o cyclonedx-json="$JSON_DIR/sbom.cdx.json" -q 2>/dev/null \
      && echo "  CycloneDX SBOM written to $JSON_DIR/sbom.cdx.json"
  else
    echo "  syft installed. Run with --json DIR to generate an SBOM."
  fi
else
  tool_missing "syft" "brew install syft  (or: https://github.com/anchore/syft/releases)"
fi

# ---------- 7. Final summary ----------
section "SUMMARY"
if [ "$OVERALL_EXIT" -eq 0 ]; then
  echo "All available tools completed without high/critical findings."
  echo "(Tools that weren't installed are treated as 'not run', not 'pass'.)"
else
  echo "! One or more tools reported high/critical findings."
  echo "  Review the output above and any JSON in $JSON_DIR/."
fi
echo
echo "Note: this is a worklist, not a verdict. Read findings in context, and"
echo "remember that absence of findings is not proof of absence of issues."

exit $OVERALL_EXIT
