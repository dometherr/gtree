#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

root="$PWD"
if [[ -n "$(git status --porcelain)" ]]; then
  echo "Commit the release candidate before scanning so the results identify an exact commit." >&2
  exit 2
fi

gitleaks_bin="${GITLEAKS_BIN:-$(command -v gitleaks || true)}"
semgrep_bin="${SEMGREP_BIN:-$(command -v semgrep || true)}"
if [[ -z "$gitleaks_bin" || -z "$semgrep_bin" ]]; then
  echo "Install Gitleaks and Semgrep Community Edition, or set GITLEAKS_BIN and SEMGREP_BIN. See docs/SECURITY.md." >&2
  exit 2
fi

commit="$(git rev-parse HEAD)"
mkdir -p .gtree/security/reports
report="$(mktemp -d "$root/.gtree/security/reports/${commit}.XXXXXX")"
snapshot="$(mktemp -d)"
trap 'rm -rf "$snapshot"' EXIT
git archive "$commit" | tar -xf - -C "$snapshot"

failed=0
run_check() {
  local label="$1"
  shift
  echo "## $label"
  if "$@"; then
    echo "$label: passed"
  else
    echo "$label: findings or scan error; review required" >&2
    failed=1
  fi
}

export SEMGREP_SEND_METRICS=off SEMGREP_ENABLE_VERSION_CHECK=0
export SEMGREP_SETTINGS_FILE="$report/semgrep-settings.yml"
export SEMGREP_LOG_FILE="$report/semgrep.log" SEMGREP_VERSION_CACHE_PATH="$report/semgrep-version"
unset SEMGREP_APP_TOKEN
{
  echo "Security scan for $commit"
  date -u '+%Y-%m-%dT%H:%M:%SZ'
  "$gitleaks_bin" version
  "$semgrep_bin" --version
  run_check "Git history secrets" "$gitleaks_bin" git --config "$snapshot/.gitleaks.toml" --no-banner --redact=100 --report-format json \
    --report-path "$report/history.json" --log-opts="--text $commit" "$root"
  run_check "Tracked file secrets" "$gitleaks_bin" dir --config "$snapshot/.gitleaks.toml" --no-banner --redact=100 --report-format json \
    --report-path "$report/files.json" "$snapshot"
  run_check "Dependency advisories and vendor integrity" python3 "$snapshot/scripts/check-dependencies.py" "$snapshot" "$report/dependencies.json"
  run_check "Source analysis" "$semgrep_bin" scan --config p/swift --config p/javascript --config p/python \
    --config "$snapshot/scripts/security-rules.yml" \
    --metrics=off --disable-version-check --error --no-git-ignore --exclude '**/vendor/**' \
    --json --output "$report/semgrep.json" "$snapshot/Sources" "$snapshot/scripts"
  echo "Reports: $report"
  if [[ "$failed" == 0 ]]; then
    echo "Automated security checks passed. Complete the manual review in docs/SECURITY.md."
  else
    echo "Security checks require review before release." >&2
    exit 1
  fi
} 2>&1 | tee "$report/summary.log"
