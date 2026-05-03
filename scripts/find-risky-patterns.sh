#!/usr/bin/env bash
# find-risky-patterns.sh - Grep for the specific patterns Phase 2 cares about.
#
# Run from inside a clone. Output is grouped by category. Most matches will
# be false positives — that's fine, the cost of grep is low. The goal is to
# produce a worklist of "look at these specific lines" rather than a verdict.
#
# Usage:
#   cd /path/to/repo
#   bash find-risky-patterns.sh                  # all categories
#   bash find-risky-patterns.sh telemetry        # just one
#
# Categories: telemetry, triggers, init, dynamic, supply, ci, secrets

set -eu

CATEGORY="${1:-all}"

EXCLUDE='--exclude-dir=.git --exclude-dir=node_modules --exclude-dir=vendor --exclude-dir=target --exclude-dir=dist --exclude-dir=build'
SOURCE_EXTS='--include=*.go --include=*.py --include=*.ts --include=*.tsx --include=*.js --include=*.jsx --include=*.rs --include=*.rb --include=*.java --include=*.kt --include=*.swift --include=*.c --include=*.cpp --include=*.cs --include=*.php --include=*.sh --include=*.yml --include=*.yaml --include=*.json --include=*.toml'
NON_TEST() { grep -v '_test\.\|/test/\|/tests/\|\.test\.\|spec/\|/spec\.\|__tests__'; }

hr() { printf '\n%s\n' '----------------------------------------------------------------------'; }
section() { hr; echo "[ $1 ]"; hr; }

run_telemetry() {
  section "TELEMETRY / ANALYTICS SDK NAMES"
  grep -rn $EXCLUDE $SOURCE_EXTS \
    -E 'segment\.io|mixpanel|amplitude|datadog|sentry|posthog|honeycomb|telemetry|analytics|usage_stats|first_run' \
    . 2>/dev/null | NON_TEST | head -30 || echo "  (none found)"

  section "REMOTE URLs (review against README's stated integrations)"
  grep -rhno $EXCLUDE $SOURCE_EXTS \
    -E '"https?://[^"]+"' . 2>/dev/null \
    | sort -u \
    | grep -v '127.0.0.1\|localhost\|0.0.0.0\|example\.com\|example\.org' \
    | head -40
}

run_triggers() {
  section "DATE-BASED CONDITIONALS (look for hardcoded future dates as gates)"
  grep -rn $EXCLUDE $SOURCE_EXTS \
    -E 'time\.Date\(|datetime\(|new Date\([0-9]' . 2>/dev/null | NON_TEST | head -20 || echo "  (none)"

  section "ENVIRONMENT VARIABLE READS (categorize each: API key, config, debug, OR something else)"
  grep -rhno $EXCLUDE $SOURCE_EXTS \
    -E 'os\.Getenv\("[^"]+"\)|os\.LookupEnv\("[^"]+"\)|process\.env\.[A-Z_]+|os\.environ(\.get)?\(["\x27][^"\x27]+["\x27]' \
    . 2>/dev/null \
    | NON_TEST | sort -u | head -50

  section "HOSTNAME / MACHINE FINGERPRINTING"
  grep -rn $EXCLUDE $SOURCE_EXTS \
    -E 'os\.Hostname|gethostname|os\.uname|/etc/hostname|machine.?id|MACHINE_GUID' \
    . 2>/dev/null | NON_TEST | head -10 || echo "  (none)"
}

run_init() {
  section "GO init() FUNCTIONS (each runs at import — read every one)"
  grep -rn --include="*.go" '^func init()' . 2>/dev/null | NON_TEST | head -30 || echo "  (none)"

  section "PYTHON __init__.py SIZES (large ones run a lot at import)"
  find . -name '__init__.py' -not -path './.git/*' -not -path '*/node_modules/*' -print0 2>/dev/null \
    | xargs -0 wc -l 2>/dev/null | sort -rn | head -10

  section "PYTHON .pth FILES (run arbitrary code at Python startup)"
  find . -name '*.pth' -not -path './.git/*' 2>/dev/null | head -5 || echo "  (none)"

  section "PYTHON sitecustomize.py / usercustomize.py"
  find . \( -name 'sitecustomize.py' -o -name 'usercustomize.py' \) -not -path './.git/*' 2>/dev/null || echo "  (none)"

  section "RUST build.rs FILES (run with full FS/network access at build)"
  find . -name 'build.rs' -not -path './target/*' -not -path './.git/*' 2>/dev/null | head -10 || echo "  (none)"
}

run_dynamic() {
  section "REVERSE-SHELL PATTERNS (most matches are false positives)"
  grep -rn $EXCLUDE $SOURCE_EXTS \
    -E '/dev/tcp/|nc -e|bash -i|/bin/sh -i|sh -i\b|mkfifo' \
    . 2>/dev/null | NON_TEST | head -10 || echo "  (none)"

  section "DYNAMIC CODE EXECUTION"
  grep -rn $EXCLUDE $SOURCE_EXTS \
    -E '\beval\(|\bexec\(|new Function\(|Function\(["\x27]' \
    . 2>/dev/null | NON_TEST | head -20 || echo "  (none)"

  section "GO DYNAMIC LOADING"
  grep -rn --include="*.go" \
    -E 'plugin\.Open|reflect\.MakeFunc' \
    . 2>/dev/null | NON_TEST | head -10 || echo "  (none)"

  section "BASE64 DECODE — context matters (decode→exec is bad, decode→data is fine)"
  grep -rn $EXCLUDE $SOURCE_EXTS \
    -E 'base64.*[Dd]ecode|atob\(|fromCharCode' \
    . 2>/dev/null | NON_TEST | head -15 || echo "  (none)"

  section "SUSPICIOUS TLDs IN URLs"
  grep -rEn $EXCLUDE $SOURCE_EXTS \
    'https?://[a-z0-9.-]+\.(ru|cn|tk|xyz|top|click|ml|ga|cf)\b' \
    . 2>/dev/null | head -10 || echo "  (none)"

  section "LONG HEX/OCTAL STRINGS (potential obfuscation)"
  grep -rEn $EXCLUDE $SOURCE_EXTS \
    '\\x[0-9a-f]{2}\\x[0-9a-f]{2}\\x[0-9a-f]{2}\\x[0-9a-f]{2}' \
    . 2>/dev/null | NON_TEST | head -5 || echo "  (none)"
}

run_supply() {
  section "POSTINSTALL / INSTALL SCRIPTS IN package.json (THE classic vector)"
  for pkg in $(find . -name 'package.json' -not -path './node_modules/*' -not -path './.git/*' 2>/dev/null | head -10); do
    hooks=$(python3 -c "
import json
try:
    d = json.load(open('$pkg'))
    s = d.get('scripts', {})
    for k in ['preinstall', 'install', 'postinstall', 'preuninstall', 'postuninstall', 'prepublish', 'prepare']:
        if k in s:
            print(f'  {k}: {s[k]}')
except Exception as e:
    pass
" 2>/dev/null)
    if [ -n "$hooks" ]; then
      echo "$pkg:"
      echo "$hooks"
    fi
  done

  section "GO MODULE DIRECT DEPS"
  if [ -f go.mod ]; then
    awk '/^require \(/,/^\)/' go.mod 2>/dev/null | grep -v '// indirect' | grep -E 'github|gopkg|golang.org|google\.golang' | head -30
  else
    echo "  (no go.mod)"
  fi

  section "PINNED-OR-NOT GITHUB ACTIONS (full SHA = good, just @vN = retargetable)"
  if [ -d .github/workflows ]; then
    grep -rhn 'uses:' .github/workflows/*.yml 2>/dev/null \
      | grep -v '^#' \
      | sed 's/^/  /' | head -30
  else
    echo "  (no .github/workflows)"
  fi
}

run_ci() {
  section "DANGEROUS WORKFLOW TRIGGERS"
  if [ -d .github/workflows ]; then
    for f in .github/workflows/*.yml .github/workflows/*.yaml; do
      [ -f "$f" ] || continue
      if grep -q 'pull_request_target' "$f" 2>/dev/null; then
        echo "  ! $f uses pull_request_target — review carefully"
      fi
      if grep -q 'workflow_run' "$f" 2>/dev/null; then
        echo "  ? $f uses workflow_run — verify trigger scope"
      fi
      if grep -q 'repository_dispatch' "$f" 2>/dev/null; then
        echo "  ? $f uses repository_dispatch — verify what can trigger it"
      fi
    done
  else
    echo "  (no .github/workflows)"
  fi

  section "WORKFLOW PERMISSION POSTURE"
  if [ -d .github/workflows ]; then
    for f in .github/workflows/*.yml .github/workflows/*.yaml; do
      [ -f "$f" ] || continue
      if ! grep -q '^permissions:' "$f" 2>/dev/null; then
        echo "  ! $f has no top-level permissions: block (gets org default)"
      fi
    done
  fi

  section "SECRETS USAGE IN WORKFLOWS"
  if [ -d .github/workflows ]; then
    grep -rhn 'secrets\.' .github/workflows/*.yml 2>/dev/null | head -20
  fi
}

run_secrets() {
  section "SECRETS IN GIT HISTORY (would be a real problem)"
  # quick heuristic — proper tools (gitleaks, trufflehog) do this better
  git log --all -p 2>/dev/null \
    | grep -E '(api[_-]?key|secret|password|token).*=.*["\x27][a-zA-Z0-9_]{20,}' \
    | head -10 \
    || echo "  (no obvious matches — run gitleaks for proper scan)"

  section "FILES NAMED LIKE THEY SHOULDN'T BE COMMITTED"
  find . -not -path './.git/*' \
    \( -name '.env' -o -name '.env.local' -o -name '*.pem' -o -name '*.key' \
       -o -name 'id_rsa' -o -name '.aws/credentials' \
       -o -name 'serviceAccountKey.json' -o -name 'credentials.json' \) \
    2>/dev/null | head || echo "  (none)"

  section "HARDCODED TOKENS / KEYS (rough heuristic)"
  grep -rEn $EXCLUDE $SOURCE_EXTS \
    -E '(api[_-]?key|secret|password|token|bearer)\s*[:=]\s*["\x27][A-Za-z0-9_/+=-]{20,}' \
    . 2>/dev/null | NON_TEST | head -10 || echo "  (none in source)"
}

case "$CATEGORY" in
  telemetry) run_telemetry ;;
  triggers)  run_triggers ;;
  init)      run_init ;;
  dynamic)   run_dynamic ;;
  supply)    run_supply ;;
  ci)        run_ci ;;
  secrets)   run_secrets ;;
  all|"")
    run_telemetry
    run_triggers
    run_init
    run_dynamic
    run_supply
    run_ci
    run_secrets
    ;;
  *)
    echo "Unknown category: $CATEGORY" >&2
    echo "Use one of: telemetry, triggers, init, dynamic, supply, ci, secrets, all" >&2
    exit 1
    ;;
esac

hr
echo "Done. Output above is a worklist, not a verdict — read each match in context."
