#!/usr/bin/env bash
# check-deps.sh - Dependency hygiene checks across ecosystems.
#
# Run from inside a clone. Detects which dep ecosystems the project uses,
# reports lockfile presence, and suggests vulnerability scanners to run
# (with the actual command). Doesn't run scanners itself by default —
# they may not be installed, and you may want to choose which.
#
# Usage:
#   cd /path/to/repo
#   bash check-deps.sh               # report only
#   bash check-deps.sh --run         # also run scanners that are installed

set -eu

RUN_SCANNERS=0
[ "${1:-}" = "--run" ] && RUN_SCANNERS=1

hr() { printf '\n%s\n' '----------------------------------------------------------------------'; }
section() { hr; echo "[ $1 ]"; hr; }

found_any=0

# ---- Go ----
if [ -f go.mod ]; then
  found_any=1
  section "GO"
  echo "go.mod present"
  if [ -f go.sum ]; then
    echo "go.sum present ($(wc -l < go.sum | tr -d ' ') entries) — Go enforces hash integrity at build"
  else
    echo "! go.sum MISSING — builds will not verify dep hashes"
  fi
  echo
  echo "Direct deps:"
  awk '/^require \(/,/^\)/' go.mod 2>/dev/null | grep -v '// indirect' | grep -v '^require\|^)' | head -30
  echo
  echo "Suggested scanners:"
  echo "  go mod verify              # cryptographic integrity of cache"
  echo "  govulncheck ./...          # known vulns (Go team)"
  echo "  osv-scanner --recursive .  # known vulns (Google, multi-ecosystem)"
  if [ "$RUN_SCANNERS" -eq 1 ]; then
    if command -v go >/dev/null 2>&1; then
      echo
      echo "--- go mod verify ---"
      go mod verify 2>&1 || echo "(failed)"
    fi
    if command -v govulncheck >/dev/null 2>&1; then
      echo
      echo "--- govulncheck ./... ---"
      govulncheck ./... 2>&1 | head -50 || echo "(failed)"
    fi
    if command -v osv-scanner >/dev/null 2>&1; then
      echo
      echo "--- osv-scanner ---"
      osv-scanner --recursive . 2>&1 | tail -30 || echo "(failed)"
    fi
  fi
fi

# ---- Node ----
if [ -f package.json ]; then
  found_any=1
  section "NODE"
  echo "package.json present"
  for lf in package-lock.json yarn.lock pnpm-lock.yaml; do
    [ -f "$lf" ] && echo "$lf present"
  done
  if [ ! -f package-lock.json ] && [ ! -f yarn.lock ] && [ ! -f pnpm-lock.yaml ]; then
    echo "! NO LOCKFILE — every install can pull a different version"
  fi
  echo
  echo "Postinstall hooks (re-check by hand):"
  python3 -c "
import json
try:
    d = json.load(open('package.json'))
    s = d.get('scripts', {})
    found = False
    for k in ['preinstall','install','postinstall','prepublish','prepare']:
        if k in s:
            print(f'  {k}: {s[k]}')
            found = True
    if not found:
        print('  (none)')
except Exception:
    pass
"
  echo
  echo "Suggested scanners:"
  echo "  npm audit                  # built-in"
  echo "  npm audit signatures       # cryptographic provenance (newer)"
  echo "  osv-scanner --recursive .  # multi-ecosystem"
  echo "  trivy fs --scanners vuln . # multi-ecosystem"
  if [ "$RUN_SCANNERS" -eq 1 ] && command -v npm >/dev/null 2>&1; then
    echo
    echo "--- npm audit ---"
    npm audit 2>&1 | head -40 || echo "(failed)"
  fi
fi

# ---- Python ----
py_found=0
for f in requirements.txt pyproject.toml Pipfile setup.py setup.cfg; do
  if [ -f "$f" ]; then py_found=1; fi
done
if [ "$py_found" -eq 1 ]; then
  found_any=1
  section "PYTHON"
  for f in requirements.txt requirements-dev.txt pyproject.toml Pipfile setup.py setup.cfg; do
    [ -f "$f" ] && echo "$f present"
  done
  for f in Pipfile.lock poetry.lock requirements.lock; do
    [ -f "$f" ] && echo "$f present (lockfile)"
  done
  echo
  if [ -f requirements.txt ]; then
    echo "requirements.txt deps (top 20):"
    grep -v '^#\|^$\|^-' requirements.txt | head -20 | sed 's/^/  /'
  fi
  if [ -f setup.py ]; then
    echo
    echo "! setup.py present — runs arbitrary Python at install time. Read it."
  fi
  echo
  echo "Suggested scanners:"
  echo "  pip-audit                  # PyPA, recommended"
  echo "  safety check               # pyup.io"
  echo "  osv-scanner --recursive .  # multi-ecosystem"
  if [ "$RUN_SCANNERS" -eq 1 ] && command -v pip-audit >/dev/null 2>&1; then
    echo
    echo "--- pip-audit ---"
    pip-audit 2>&1 | head -40 || echo "(failed)"
  fi
fi

# ---- Rust ----
if [ -f Cargo.toml ]; then
  found_any=1
  section "RUST"
  echo "Cargo.toml present"
  [ -f Cargo.lock ] && echo "Cargo.lock present" || echo "! No Cargo.lock"
  echo
  echo "Direct deps:"
  awk '/^\[dependencies\]/,/^\[/' Cargo.toml | grep -v '^\[' | head -30
  echo
  buildrs=$(find . -name 'build.rs' -not -path './target/*' 2>/dev/null)
  if [ -n "$buildrs" ]; then
    echo "! build.rs files (run at compile time with FS+network):"
    echo "$buildrs" | sed 's/^/  /'
  fi
  echo
  echo "Suggested scanners:"
  echo "  cargo audit                # RustSec advisory db"
  echo "  cargo deny check           # supply-chain policy"
  echo "  osv-scanner --recursive .  # multi-ecosystem"
  if [ "$RUN_SCANNERS" -eq 1 ] && command -v cargo-audit >/dev/null 2>&1; then
    echo
    echo "--- cargo audit ---"
    cargo audit 2>&1 | head -40 || echo "(failed)"
  fi
fi

# ---- Ruby ----
if [ -f Gemfile ]; then
  found_any=1
  section "RUBY"
  echo "Gemfile present"
  [ -f Gemfile.lock ] && echo "Gemfile.lock present" || echo "! No Gemfile.lock"
  echo
  echo "Suggested scanners:"
  echo "  bundle audit              # bundler-audit gem"
  echo "  osv-scanner --recursive ."
fi

# ---- GitHub Actions ----
if [ -d .github/workflows ]; then
  found_any=1
  section "GITHUB ACTIONS (also a dep surface)"
  echo "Pinned-or-not breakdown:"
  pinned=0
  unpinned=0
  while IFS= read -r line; do
    if echo "$line" | grep -qE 'uses:.*@[a-f0-9]{40}'; then
      pinned=$((pinned+1))
    elif echo "$line" | grep -qE 'uses:.*@v[0-9]'; then
      unpinned=$((unpinned+1))
    fi
  done < <(grep -rh 'uses:' .github/workflows/ 2>/dev/null | grep -v '^#')
  echo "  Pinned to SHA: $pinned"
  echo "  Pinned to tag: $unpinned"
  if [ "$unpinned" -gt 0 ]; then
    echo "  ! tag-pinning lets the action's maintainer retarget the tag"
  fi
  echo
  echo "Suggested:"
  echo "  ratchet pin .github/workflows/*.yml   # auto-pin to SHAs"
  echo "  pinact run                            # alt tool"
  echo "  zizmor .github/workflows              # workflow security linter"
fi

# ---- Generic / SBOM ----
section "SBOM GENERATION (run on every release; answers 'do we use X?' fast)"
echo "Suggested:"
echo "  syft .                            # Anchore"
echo "  cdxgen -o sbom.json .             # CycloneDX"
echo "  trivy fs --format cyclonedx .     # also produces SBOM"

if [ "$found_any" -eq 0 ]; then
  echo "No dep manifests detected. Either this isn't a software project or it"
  echo "uses an ecosystem this script doesn't recognize."
fi

hr
if [ "$RUN_SCANNERS" -eq 0 ]; then
  echo "Run with --run to execute the suggested scanners that are installed."
fi
