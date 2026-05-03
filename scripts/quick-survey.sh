#!/usr/bin/env bash
# quick-survey.sh - First-pass survey of a repository checkout.
#
# Run from inside a clone of the repo you're reviewing. Produces a quick
# orientation: scope, languages, contributors, age, structure. Does not
# itself find vulnerabilities — it's the "where am I?" map you read before
# diving into Phase 1.
#
# Usage:
#   cd /path/to/cloned/repo
#   bash quick-survey.sh
#
# Output is plain text on stdout, designed to be copy-pasteable into a review.

set -eu

hr() { printf '%s\n' '======================================================================'; }
section() { echo; hr; echo "$1"; hr; }

if [ ! -d .git ]; then
  echo "warn: no .git directory found — running outside a git checkout" >&2
fi

section "REPOSITORY ORIENTATION"
echo "Path: $(pwd)"
if [ -d .git ]; then
  echo "Remote(s):"
  git remote -v 2>/dev/null | sed 's/^/  /' || echo "  (none)"
  echo "Current SHA: $(git rev-parse HEAD 2>/dev/null || echo unknown)"
  echo "Current branch: $(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo unknown)"
fi

section "STATED PURPOSE (top of README)"
for f in README.md README.rst README.txt README; do
  if [ -f "$f" ]; then
    head -30 "$f"
    break
  fi
done

section "LICENSE"
for f in LICENSE LICENSE.md LICENSE.txt COPYING; do
  if [ -f "$f" ]; then
    echo "$f (first 5 lines):"
    head -5 "$f" | sed 's/^/  /'
    break
  fi
done

section "SCOPE"
echo "Total files (excluding .git):"
find . -type f -not -path './.git/*' -not -path './node_modules/*' -not -path './vendor/*' 2>/dev/null | wc -l

echo
echo "Lines per language (top 8):"
{
  for ext in go py ts tsx js jsx rs java rb php c cpp h hpp cs swift kt scala lua sh yml yaml toml json md; do
    count=$(find . -name "*.${ext}" -not -path './.git/*' -not -path './node_modules/*' -not -path './vendor/*' -print0 2>/dev/null \
            | xargs -0 wc -l 2>/dev/null | tail -1 | awk '{print $1}')
    [ -n "${count:-}" ] && [ "$count" -gt 0 ] 2>/dev/null && printf '  %-6s %s\n' ".$ext" "$count"
  done
} | sort -k2 -rn | head -8

section "DIRECTORY STRUCTURE (depth 2)"
find . -maxdepth 2 -type d -not -path './.git*' -not -path './node_modules*' -not -path './vendor*' 2>/dev/null \
  | sort | sed 's|^\./||;s|^[^/]*$|  &/|;s|/| / |g'

section "GIT HISTORY"
if [ -d .git ]; then
  total=$(git log --oneline 2>/dev/null | wc -l)
  echo "Total commits: $total"
  echo "First commit:  $(git log --reverse --pretty='%aI %an %s' 2>/dev/null | head -1)"
  echo "Last commit:   $(git log -1 --pretty='%aI %an %s' 2>/dev/null)"
  echo
  echo "Top contributors (commits):"
  git log --pretty='%an' 2>/dev/null | sort | uniq -c | sort -rn | head -10 | sed 's/^/  /'
  echo
  echo "Recent 10 commits:"
  git log --oneline -10 2>/dev/null | sed 's/^/  /'
fi

section "DEPENDENCY MANIFESTS PRESENT"
for f in go.mod go.sum package.json package-lock.json yarn.lock pnpm-lock.yaml \
         Cargo.toml Cargo.lock requirements.txt Pipfile Pipfile.lock pyproject.toml \
         poetry.lock Gemfile Gemfile.lock composer.json composer.lock; do
  if [ -f "$f" ]; then
    size=$(wc -l < "$f" 2>/dev/null | tr -d ' ')
    printf "  %-25s (%s lines)\n" "$f" "$size"
  fi
done

section "CI / WORKFLOW FILES"
if [ -d .github/workflows ]; then
  ls -1 .github/workflows/*.yml .github/workflows/*.yaml 2>/dev/null | sed 's/^/  /'
fi
for f in .gitlab-ci.yml .circleci/config.yml .travis.yml Jenkinsfile azure-pipelines.yml; do
  [ -e "$f" ] && echo "  $f"
done

section "INSTALL/POSTINSTALL ENTRY POINTS (review these by hand)"
# package.json scripts block
if [ -f package.json ]; then
  echo "package.json scripts:"
  python3 -c "import json; d=json.load(open('package.json')); print(json.dumps(d.get('scripts', {}), indent=2))" 2>/dev/null | sed 's/^/  /' || echo "  (could not parse)"
fi
# nested package.jsons (npm wrappers)
nested=$(find . -name 'package.json' -not -path './node_modules/*' -not -path './.git/*' 2>/dev/null | grep -v '^./package.json$' | head -10)
if [ -n "$nested" ]; then
  echo
  echo "Nested package.json files (each may have its own scripts block):"
  echo "$nested" | sed 's/^/  /'
fi
# Rust build.rs
buildrs=$(find . -name 'build.rs' -not -path './target/*' 2>/dev/null | head -5)
[ -n "$buildrs" ] && echo && echo "Rust build.rs files:" && echo "$buildrs" | sed 's/^/  /'
# Python setup.py / .pth
pyhooks=$(find . -name 'setup.py' -o -name 'sitecustomize.py' -o -name 'usercustomize.py' -o -name '*.pth' 2>/dev/null | grep -v '__pycache__' | head -5)
[ -n "$pyhooks" ] && echo && echo "Python install hooks:" && echo "$pyhooks" | sed 's/^/  /'
# Generic install scripts in scripts/ or root
inst=$(ls install.sh setup.sh bootstrap.sh 2>/dev/null; ls scripts/install*.sh scripts/setup*.sh scripts/bootstrap*.sh 2>/dev/null) || true
[ -n "$inst" ] && echo && echo "Install/setup scripts:" && echo "$inst" | sed 's/^/  /'

section "DONE"
echo "Next: read SKILL.md and run Phase 1 from references/phase-1-due-diligence.md"
