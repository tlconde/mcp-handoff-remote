#!/bin/bash
# Pre-commit privacy check. Private patterns are read from untracked .scrub-values.
# See docs/runbooks/pre-commit-privacy-check.md.
set -euo pipefail
# Case-insensitive grep folds letters outside ASCII only in a UTF-8 locale.
# C folds ASCII only. Prefer C.UTF-8, and say so when it is not installed.
if LC_ALL=C.UTF-8 locale >/dev/null 2>&1; then
  export LC_ALL=C.UTF-8
else
  export LC_ALL=C
  echo "WARN: C.UTF-8 is unavailable; case-insensitive matching covers ASCII only" >&2
fi
umask 077

root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"

if [[ ! -s .scrub-values ]]; then
  echo "FAIL: .scrub-values missing or empty — this check is inert; see docs/runbooks/pre-commit-privacy-check.md" >&2
  exit 1
fi

patterns=$(mktemp)
rawpat=$(mktemp)
blob=$(mktemp)
report=$(mktemp)
onepat=$(mktemp)
hits=$(mktemp)
bytehits=$(mktemp)
merged=$(mktemp)
rawdiff=$(mktemp)
pathfile=$(mktemp)
endings=$(mktemp)
session_ids=$(mktemp)
hexfile=$(mktemp)
idhits=$(mktemp)
cleanup() { rm -f "$patterns" "$rawpat" "$blob" "$report" "$onepat" "$hits" "$bytehits" "$merged" "$rawdiff" "$pathfile" "$endings" "$session_ids" "$hexfile" "$idhits"; }
trap cleanup EXIT

# A leading UTF-8 BOM becomes part of the first expression. CRLF is one line
# ending, so the CR before a newline is removed first. A lone CR is then turned
# into a newline. Deleting every CR would join a CR-only list into one pattern.
bom=$(head -c 3 .scrub-values | od -An -tx1 | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')
if [[ "$bom" == "efbbbf" ]]; then
  tail -c +4 .scrub-values > "$endings"
else
  cp .scrub-values "$endings"
fi
awk '{ sub(/\r$/, ""); print }' "$endings" | tr '\r' '\n' > "$rawpat"

# Drop blank lines and # comments before the pattern file is used. A blank
# pattern matches every line, and a comment is not a pattern.
set +e
grep -a -E -v '^[[:space:]]*(#|$)' "$rawpat" > "$patterns"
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

# A pattern that matches the empty string matches every line. `q*` is one.
n=0
while IFS= read -r pat || [[ -n "${pat:-}" ]]; do
  n=$((n + 1))
  printf '%s\n' "$pat" > "$onepat"
  printf '\n' > "$hits"
  set +e
  grep -a -i -E -q -f "$onepat" "$hits"
  erc=$?
  set -e
  if [[ "$erc" -ge 2 ]]; then
    echo "FAIL: malformed pattern in .scrub-values (pattern ${n}, grep exit ${erc})" >&2
    exit 1
  fi
  if [[ "$erc" -eq 0 ]]; then
    echo "FAIL: pattern ${n} matches the empty string" >&2
    exit 1
  fi
done < "$patterns"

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

# Transcript ids with the dashes removed, collected once. A path or line is
# lowercased and every non-hex character is deleted, then these strings are
# fixed-string matches. That catches an id split by "/" and an id written as
# 32 hex. Only a 32-hex transcript name is kept, so some other *.jsonl file
# cannot match a path by accident.
find "$projects" -type f -name '*.jsonl' -print | while IFS= read -r jsonl; do
  base="${jsonl##*/}"
  base="${base%.jsonl}"
  id_hex=$(printf '%s' "$base" | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C tr -cd '0123456789abcdef')
  if [[ "$id_hex" =~ ^[0-9a-f]{32}$ ]]; then
    printf '%s\n' "$id_hex"
  fi
done | sort -u > "$session_ids"

# Same alternation as the retired AGENTS.md check. Stored as hex so this file
# does not contain the words it reports. Word boundaries keep matches inside
# "another" and "therefore" from counting, and from hiding a real match.
# Matching is case-insensitive, as the retired check's grep -i was.
pronoun_alt=$(printf '\x73\x68\x65|\x68\x65\x72|\x68\x65\x72\x73|\x68\x65\x72\x73\x65\x6c\x66|\x68\x65|\x68\x69\x6d|\x68\x69\x73')
pronoun_re="\\b(${pronoun_alt})\\b"
residue_re=$(printf '\x66\x6f\x72 \x74\x68\x65\x69\x72[.:,]|\x69\x73 \x66\x6f\x72 \x74\x68\x65\x69\x72|\x74\x68\x65\x79 \x6f\x70\x65\x6e\x73|\x74\x68\x65\x79 \x72\x75\x6e\x73|\x74\x68\x65\x79 \x77\x61\x73')

# BSD grep in a UTF-8 locale drops a line that is not valid UTF-8, so a
# Latin-1 byte hides the rest of that line. GNU grep -a keeps the line.
# Search again with LC_ALL=C and keep rows the first search missed.
grep_with_byte_fallback() {
  local rc=0 crc=0
  # `||` keeps a no-match (exit 1) from aborting under set -e.
  grep -a -n "$@" > "$hits" || rc=$?
  if [[ "$rc" -ge 2 ]]; then
    return "$rc"
  fi
  if [[ "${LC_ALL:-}" == "C.UTF-8" ]]; then
    LC_ALL=C grep -a -n "$@" > "$bytehits" || crc=$?
    if [[ "$crc" -ge 2 ]]; then
      return "$crc"
    fi
    if [[ "$crc" -eq 0 ]]; then
      awk '!seen[$0]++' "$hits" "$bytehits" > "$merged"
      cat "$merged" > "$hits"
      rc=0
    fi
  fi
  return "$rc"
}

# Shorten every UUID so a report line cannot contain a full id. The first
# eight hex digits are kept, lowercased, and the rest becomes "...".
shorten_uuid_text() {
  local rest="$1" out="" match eight
  while [[ "$rest" =~ ([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}) ]]; do
    match="${BASH_REMATCH[1]}"
    eight=$(printf '%s' "${match:0:8}" | tr '[:upper:]' '[:lower:]')
    out+="${rest%%"$match"*}${eight}..."
    rest="${rest#*"$match"}"
  done
  printf '%s%s' "$out" "$rest"
}

# First matching pattern, if any, replaces the path in later report lines.
# Every match also gets its own "path redacted (pattern N)" line.
# A real session id in the path replaces it with "path redacted (session id)".
scan_path() {
  local f="$1" pat grc uuid id_lc
  local n=0 session_hit=0 urc
  display_path=$f
  printf '%s\n' "$f" > "$pathfile"
  while IFS= read -r pat || [[ -n "${pat:-}" ]]; do
    n=$((n + 1))
    printf '%s\n' "$pat" > "$onepat"
    set +e
    grep -a -i -E -q -f "$onepat" "$pathfile"
    grc=$?
    set -e
    if [[ "$grc" -ge 2 ]]; then
      echo "FAIL: scrub grep failed on pattern ${n} (exit ${grc})" >&2
      exit 1
    fi
    if [[ "$grc" -eq 0 ]]; then
      if [[ "$display_path" == "$f" ]]; then
        display_path="path redacted (pattern ${n})"
      fi
      printf 'path redacted (pattern %s)\n' "$n" >> "$report"
    fi
  done < "$patterns"

  # Same UUID pattern and transcript lookup as the staged-content check.
  set +e
  grep -a -o -E -i '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' "$pathfile" > "$hits"
  urc=$?
  set -e
  if [[ "$urc" -ge 2 ]]; then
    echo "FAIL: session-id grep failed (exit ${urc})" >&2
    exit 1
  fi
  if [[ "$urc" -eq 0 ]]; then
    while IFS= read -r uuid || [[ -n "${uuid:-}" ]]; do
      [[ -n "$uuid" ]] || continue
      id_lc=$(printf '%s' "$uuid" | tr '[:upper:]' '[:lower:]')
      if compgen -G "${projects}/*/${id_lc}.jsonl" > /dev/null; then
        session_hit=1
        break
      fi
    done < "$hits"
  fi
  # Dashes may be missing, or a slash may sit in the middle of the id.
  # Lowercase the path, delete every non-hex character, and grep -F that
  # string for a known transcript id with its dashes removed.
  if [[ "$session_hit" -eq 0 && -s "$session_ids" ]]; then
    printf '%s' "$f" | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C tr -cd '0123456789abcdef' > "$hexfile"
    if [[ -s "$hexfile" ]]; then
      set +e
      grep -a -F -q -f "$session_ids" "$hexfile"
      urc=$?
      set -e
      if [[ "$urc" -ge 2 ]]; then
        echo "FAIL: session-id grep failed (exit ${urc})" >&2
        exit 1
      fi
      if [[ "$urc" -eq 0 ]]; then
        session_hit=1
      fi
    fi
  fi
  if [[ "$session_hit" -eq 1 ]]; then
    display_path="path redacted (session id)"
    printf 'path redacted (session id)\n' >> "$report"
  elif [[ "$display_path" == "$f" ]]; then
    display_path=$(shorten_uuid_text "$f")
  fi
}

# Notebook directories win over the shipped basenames, so trials/wake-smoke.js
# stays notebook-only. The whole mcp-roundtrip-evals tree is lab material.
is_notebook_only() {
  local f="$1" base notebook=1 restore=0
  base="${f##*/}"
  # Directory and basename rules are case-insensitive. Trials/x is notebook-only.
  # The option is restored before return so it does not leak to the caller.
  if ! shopt -q nocasematch; then
    restore=1
    shopt -s nocasematch
  fi
  case "$f" in
    trials|trials/*|*/trials|*/trials/*)
      notebook=0
      ;;
    product-validation-evals|product-validation-evals/*|*/product-validation-evals|*/product-validation-evals/*)
      notebook=0
      ;;
    mcp-roundtrip-evals|mcp-roundtrip-evals/*|*/mcp-roundtrip-evals|*/mcp-roundtrip-evals/*)
      notebook=0
      ;;
    deploy/ACCESS-SETUP.md|*/deploy/ACCESS-SETUP.md)
      notebook=0
      ;;
  esac
  if [[ "$notebook" -eq 1 ]]; then
    case "$base" in
      wake-smoke.js|notify-smoke.js|capability-probe-smoke.js|role-smoke.js|envelope-test.js)
        notebook=1
        ;;
      *-smoke.js|protocol-test.js|drift-eval.js|forwarder-runbook.js|*-SPEC.md|THREAT-MODEL.md|APP-INTERNALS.md|EXPERIMENT-BRIEF.md|INTERVIEWS.md|VALIDATION.md|WORKER_PROOF.md)
        notebook=0
        ;;
    esac
  fi
  if [[ "$restore" -eq 1 ]]; then
    shopt -u nocasematch
  fi
  return "$notebook"
}

# Blob ids come from the raw diff so a path like 0:README.md is not read as
# "stage 0 of README.md". Mode 160000 is a gitlink and has no blob to scan.
# T is a type change. Without it, a symlink replaced by a regular file is skipped.
if ! git -c core.quotePath=false diff --cached --raw -z --abbrev=40 --diff-filter=ACMRT > "$rawdiff"; then
  echo "FAIL: cannot list staged files" >&2
  exit 1
fi

display_path=
exec 3< "$rawdiff"
while IFS= read -r -d '' meta <&3; do
  [[ -n "$meta" ]] || continue
  if [[ "$meta" != :* ]]; then
    echo "FAIL: unreadable staged diff record" >&2
    exit 1
  fi
  newmode=$(printf '%s\n' "$meta" | awk '{print $2}')
  newsha=$(printf '%s\n' "$meta" | awk '{print $4}')
  status=$(printf '%s\n' "$meta" | awk '{print $5}')
  if [[ "$status" == R* || "$status" == C* ]]; then
    IFS= read -r -d '' _old <&3 || { echo "FAIL: staged rename is missing a path" >&2; exit 1; }
    IFS= read -r -d '' f <&3 || { echo "FAIL: staged rename is missing a path" >&2; exit 1; }
  else
    IFS= read -r -d '' f <&3 || { echo "FAIL: staged diff is missing a path" >&2; exit 1; }
  fi
  [[ -n "$f" ]] || continue

  scan_path "$f"
  if is_notebook_only "$f"; then
    printf 'NOTEBOOK-ONLY: %s\n' "$display_path" >> "$report"
  fi
  # A submodule entry is a commit id, not a file blob.
  if [[ "$newmode" == "160000" ]]; then
    continue
  fi
  if ! git cat-file blob "$newsha" > "$blob" 2>/dev/null; then
    echo "FAIL: cannot read staged content: ${display_path}" >&2
    exit 1
  fi

  set +e
  grep_with_byte_fallback -o -E -i "$pronoun_re" "$blob"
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
      printf 'PRONOUN: %s:%s: %s\n' "$display_path" "$lineno" "$word" >> "$report"
    done < "$hits"
  fi

  set +e
  grep_with_byte_fallback -o -E -i "$residue_re" "$blob"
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
      printf 'RESIDUE: %s:%s\n' "$display_path" "$lineno" >> "$report"
    done < "$hits"
  fi

  n=0
  while IFS= read -r pat || [[ -n "${pat:-}" ]]; do
    n=$((n + 1))
    printf '%s\n' "$pat" > "$onepat"
    set +e
    grep_with_byte_fallback -E -i -f "$onepat" "$blob"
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
        printf 'PRIVACY: %s:%s: pattern %s\n' "$display_path" "$lineno" "$n" >> "$report"
      done < "$hits"
    fi
  done < "$patterns"

  set +e
  grep_with_byte_fallback -o -E -i '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' "$blob"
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
        printf 'REAL SESSION ID: %s:%s: %s...\n' "$display_path" "$lineno" "${id_lc:0:8}" >> "$report"
      fi
    done < "$hits"
  fi
  # Same dashless match as scan_path, kept per line so the report still has a
  # line number. Joining every hex digit in the file would glue unrelated
  # numbers into a transcript id.
  if [[ -s "$session_ids" ]]; then
    LC_ALL=C tr '[:upper:]' '[:lower:]' < "$blob" | LC_ALL=C tr -cd '0123456789abcdef'$'\n' > "$hexfile"
    set +e
    grep -a -F -n -o -f "$session_ids" "$hexfile" > "$idhits"
    urc=$?
    set -e
    if [[ "$urc" -ge 2 ]]; then
      echo "FAIL: session-id grep failed (exit ${urc})" >&2
      exit 1
    fi
    if [[ "$urc" -eq 0 ]]; then
      while IFS= read -r row || [[ -n "${row:-}" ]]; do
        lineno="${row%%:*}"
        id_hex="${row#*:}"
        [[ "$lineno" =~ ^[0-9]+$ && "$id_hex" =~ ^[0-9a-f]{32}$ ]] || continue
        report_line=$(printf 'REAL SESSION ID: %s:%s: %s...' "$display_path" "$lineno" "${id_hex:0:8}")
        if grep -a -F -x -q -e "$report_line" "$report"; then
          continue
        fi
        printf '%s\n' "$report_line" >> "$report"
      done < "$idhits"
    fi
  fi
  rm -f "$hits"
  : > "$hits"
done
exec 3<&-

if [[ -s "$report" ]]; then
  cat "$report" >&2
  exit 1
fi
