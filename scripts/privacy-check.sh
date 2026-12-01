#!/bin/bash
# Pre-commit privacy check. Private patterns are read from untracked .scrub-values.
# See docs/runbooks/pre-commit-privacy-check.md.
set -euo pipefail
export LC_ALL=C
umask 077

root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

if [[ ! -s .scrub-values ]]; then
  echo "FAIL: .scrub-values missing or empty — this check is inert; see docs/runbooks/pre-commit-privacy-check.md" >&2
  exit 1
fi

patterns=$(mktemp)
blob=$(mktemp)
report=$(mktemp)
names=$(mktemp)
onepat=$(mktemp)
hits=$(mktemp)
cleanup() { rm -f "$patterns" "$blob" "$report" "$names" "$onepat" "$hits"; }
trap cleanup EXIT

# Drop blank lines and # comments before the pattern file is used. A blank
# pattern matches every line, and a comment is not a pattern.
set +e
grep -a -E -v '^[[:space:]]*(#|$)' .scrub-values > "$patterns"
src=$?
set -e
if [[ "$src" -ge 2 ]]; then
  echo "FAIL: cannot read .scrub-values (grep exit ${src})" >&2
  exit 1
fi
if [[ ! -s "$patterns" ]]; then
  echo "FAIL: .scrub-values has no patterns after stripping blank and comment lines" >&2
  exit 1
fi

# Compile the patterns against empty input. Exit 1 means "no match", which is
# expected. Exit 2 or higher is a bad expression and must fail the check.
set +e
grep -a -E -f "$patterns" </dev/null >/dev/null 2>&1
vrc=$?
set -e
if [[ "$vrc" -ge 2 ]]; then
  echo "FAIL: malformed pattern in .scrub-values (grep exit ${vrc})" >&2
  exit 1
fi

projects="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects"
have_jsonl=0
if [[ -d "$projects" ]]; then
  if find "$projects" -type f -name '*.jsonl' -print -quit | grep -q .; then
    have_jsonl=1
  fi
fi
if [[ "$have_jsonl" -ne 1 ]]; then
  echo "FAIL: no *.jsonl transcripts under the Claude projects directory" >&2
  exit 1
fi

# Same alternation as the retired AGENTS.md check. Stored as hex so this file
# does not contain the words it reports. Word boundaries keep matches inside
# "another" and "therefore" from counting, and from hiding a real match.
pronoun_alt=$(printf '\x73\x68\x65|\x68\x65\x72|\x68\x65\x72\x73|\x68\x65\x72\x73\x65\x6c\x66|\x68\x65|\x68\x69\x6d|\x68\x69\x73')
pronoun_re="\\b(${pronoun_alt})\\b"
residue_re=$(printf '\x66\x6f\x72 \x74\x68\x65\x69\x72[.:,]|\x69\x73 \x66\x6f\x72 \x74\x68\x65\x69\x72|\x74\x68\x65\x79 \x6f\x70\x65\x6e\x73|\x74\x68\x65\x79 \x72\x75\x6e\x73|\x74\x68\x65\x79 \x77\x61\x73')

# -z and quotePath=false keep non-ASCII names intact. ACMR is the staged set.
git -c core.quotePath=false diff --cached --name-only -z --diff-filter=ACMR > "$names"

# Notebook-only paths from the ownership table, minus the four shipped smokes
# and envelope-test.js. Those five are runtime and may be staged.
is_notebook_only() {
  local f="$1" base
  base="${f##*/}"
  case "$base" in
    wake-smoke.js|notify-smoke.js|capability-probe-smoke.js|role-smoke.js|envelope-test.js)
      return 1
      ;;
  esac
  case "$base" in
    *-smoke.js|protocol-test.js|drift-eval.js|forwarder-runbook.js|*-SPEC.md|THREAT-MODEL.md|APP-INTERNALS.md|EXPERIMENT-BRIEF.md|INTERVIEWS.md|VALIDATION.md|WORKER_PROOF.md)
      return 0
      ;;
  esac
  case "$f" in
    trials|trials/*|*/trials|*/trials/*)
      return 0
      ;;
    product-validation-evals|product-validation-evals/*|*/product-validation-evals|*/product-validation-evals/*)
      return 0
      ;;
    mcp-roundtrip-evals/calibrations|mcp-roundtrip-evals/calibrations/*|*/mcp-roundtrip-evals/calibrations|*/mcp-roundtrip-evals/calibrations/*)
      return 0
      ;;
    deploy/ACCESS-SETUP.md|*/deploy/ACCESS-SETUP.md)
      return 0
      ;;
  esac
  return 1
}

while IFS= read -r -d '' f; do
  [[ -n "$f" ]] || continue
  if is_notebook_only "$f"; then
    printf 'NOTEBOOK-ONLY: %s\n' "$f" >> "$report"
  fi

  if ! git cat-file -p ":${f}" > "$blob" 2>/dev/null; then
    echo "FAIL: cannot read staged content" >&2
    exit 1
  fi

  set +e
  grep -a -n -o -E "$pronoun_re" "$blob" > "$hits"
  prc=$?
  set -e
  if [[ "$prc" -ge 2 ]]; then
    echo "FAIL: pronoun grep failed (exit ${prc})" >&2
    exit 1
  fi
  if [[ "$prc" -eq 0 ]]; then
    while IFS= read -r row; do
      lineno="${row%%:*}"
      word="${row#*:}"
      [[ -n "$lineno" && -n "$word" ]] || continue
      printf 'PRONOUN: %s:%s: %s\n' "$f" "$lineno" "$word" >> "$report"
    done < "$hits"
  fi

  set +e
  grep -a -n -o -E "$residue_re" "$blob" > "$hits"
  rrc=$?
  set -e
  if [[ "$rrc" -ge 2 ]]; then
    echo "FAIL: residue grep failed (exit ${rrc})" >&2
    exit 1
  fi
  if [[ "$rrc" -eq 0 ]]; then
    while IFS= read -r row; do
      lineno="${row%%:*}"
      [[ -n "$lineno" ]] || continue
      printf 'RESIDUE: %s:%s\n' "$f" "$lineno" >> "$report"
    done < "$hits"
  fi

  n=0
  while IFS= read -r pat || [[ -n "${pat:-}" ]]; do
    n=$((n + 1))
    printf '%s\n' "$pat" > "$onepat"
    set +e
    grep -a -n -E -f "$onepat" "$blob" > "$hits"
    grc=$?
    set -e
    if [[ "$grc" -ge 2 ]]; then
      echo "FAIL: scrub grep failed on pattern ${n} (exit ${grc})" >&2
      exit 1
    fi
    if [[ "$grc" -eq 0 ]]; then
      while IFS= read -r row; do
        lineno="${row%%:*}"
        [[ "$lineno" =~ ^[0-9]+$ ]] || continue
        printf 'PRIVACY: %s:%s: pattern %s\n' "$f" "$lineno" "$n" >> "$report"
      done < "$hits"
    fi
  done < "$patterns"

  set +e
  grep -a -n -o -E -i '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' "$blob" > "$hits"
  urc=$?
  set -e
  if [[ "$urc" -ge 2 ]]; then
    echo "FAIL: session-id grep failed (exit ${urc})" >&2
    exit 1
  fi
  if [[ "$urc" -eq 0 ]]; then
    while IFS= read -r row; do
      lineno="${row%%:*}"
      uuid="${row#*:}"
      [[ -n "$lineno" && -n "$uuid" ]] || continue
      id_lc=$(printf '%s' "$uuid" | tr '[:upper:]' '[:lower:]')
      if compgen -G "${projects}/*/${id_lc}.jsonl" > /dev/null; then
        printf 'REAL SESSION ID: %s:%s: %s...\n' "$f" "$lineno" "${id_lc:0:8}" >> "$report"
      fi
    done < "$hits"
  fi
  rm -f "$hits"
  : > "$hits"
done < "$names"

if [[ -s "$report" ]]; then
  cat "$report" >&2
  exit 1
fi
