#!/bin/sh
# Pre-commit privacy check. Private patterns are read from untracked .scrub-values.
# See docs/runbooks/pre-commit-privacy-check.md.
set -eu

root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

if [ ! -s .scrub-values ]; then
  echo "FAIL: .scrub-values missing or empty — this check is inert; see docs/runbooks/pre-commit-privacy-check.md" >&2
  exit 1
fi

# Same alternation as the retired AGENTS.md check. Stored as hex so this file
# does not contain the words it reports.
pronoun_alt=$(printf '\x73\x68\x65|\x68\x65\x72|\x68\x65\x72\x73|\x68\x65\x72\x73\x65\x6c\x66|\x68\x65|\x68\x69\x6d|\x68\x69\x73')
pronoun_re="\\b(${pronoun_alt})\\b"
residue_re=$(printf '\x66\x6f\x72 \x74\x68\x65\x69\x72[.:,]|\x69\x73 \x66\x6f\x72 \x74\x68\x65\x69\x72|\x74\x68\x65\x79 \x6f\x70\x65\x6e\x73|\x74\x68\x65\x79 \x72\x75\x6e\x73|\x74\x68\x65\x79 \x77\x61\x73')

report=$(mktemp)
trap 'rm -f "$report"' EXIT

git diff --cached --name-only | while IFS= read -r f; do
  if [ -f "$f" ]; then
    grep -HinE "$pronoun_re" "$f" | grep -viE "other|there" || true
    grep -HinE "$residue_re" "$f" || true
  fi
done > "$report"

git diff --cached --name-only | while IFS= read -r f; do
  if [ -f "$f" ]; then
    grep -HinEf .scrub-values "$f" || true
  fi
done >> "$report"

git diff --cached --name-only | while IFS= read -r f; do
  if [ -f "$f" ]; then
    grep -hoiE "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}" "$f" || true
  fi
done | sort -u | while IFS= read -r u; do
  if [ -n "$u" ] && ls ~/.claude/projects/*/"$u".jsonl >/dev/null 2>&1; then
    echo "REAL SESSION ID: $u"
  fi
done >> "$report"

if [ -s "$report" ]; then
  cat "$report" >&2
  exit 1
fi
