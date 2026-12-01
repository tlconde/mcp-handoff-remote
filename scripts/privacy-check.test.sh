#!/bin/bash
# Fixture tests for scripts/privacy-check.sh. Planted values are invented here.
# The script under test is copied into a temporary git repository.
set -euo pipefail
export LC_ALL=C

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
token='zzexampletoken'
uuid='11111111-2222-4333-8444-555555555555'
other_uuid='00000000-0000-4000-8000-000000000099'
pronoun=$(printf '\x73\x68\x65')
pass=0
fail=0
work=$(mktemp -d /var/tmp/privacy-check-test.XXXXXX)
trap 'rm -rf "$work"' EXIT

ok() { printf 'ok %s\n' "$1"; pass=$((pass + 1)); }
bad() {
  printf 'FAIL %s (exit %s)\n' "$1" "$2"
  sed -e "s/${token}/[token]/g" -e "s/${uuid}/[uuid]/g" -e "s/${pronoun}/[word]/g" "$3" "$4" >&2 || true
  fail=$((fail + 1))
}

new_repo() {
  local dir="$1"
  mkdir -p "$dir/scripts"
  cp "$ROOT/scripts/privacy-check.sh" "$dir/scripts/privacy-check.sh"
  git -C "$dir" init -q -b main
  printf 'base\n' > "$dir/README.md"
  git -C "$dir" add README.md
  git -C "$dir" -c user.email=privacy-check@example.com -c user.name='Privacy Check' commit -q -m base
}

seed_transcript() {
  local claude="$1" id="$2"
  mkdir -p "$claude/projects/demo"
  : > "$claude/projects/demo/${id}.jsonl"
}

run_check() {
  local dir="$1" home="$2" claude="$3"
  out="$work/out" err="$work/err"
  : > "$out"
  : > "$err"
  set +e
  (
    cd "$dir"
    export HOME="$home"
    export CLAUDE_CONFIG_DIR="$claude"
    bash ./scripts/privacy-check.sh
  ) >"$out" 2>"$err"
  last_rc=$?
  set -e
}

no_secret() {
  ! grep -F -e "$token" -e "$uuid" -e "$(printf '%s' "$uuid" | tr '[:lower:]' '[:upper:]')" "$out" "$err"
}

# --- malformed pattern -------------------------------------------------------
dir="$work/malformed"
home="$work/home-malformed"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '[\n' > "$dir/.scrub-values"
printf 'hello\n' > "$dir/notes.txt"
git -C "$dir" add notes.txt
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -q 'malformed pattern' "$err"; then
  ok malformed-pattern
else
  bad malformed-pattern "$last_rc" "$out" "$err"
fi

# --- binary file -------------------------------------------------------------
dir="$work/binary"
home="$work/home-binary"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\n' "$token" > "$dir/.scrub-values"
printf 'aa\0%s\n' "$token" > "$dir/blob.bin"
git -C "$dir" add blob.bin
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -q 'pattern 1' "$err" && no_secret; then
  ok binary-file
else
  bad binary-file "$last_rc" "$out" "$err"
fi

# --- Latin-1 file ------------------------------------------------------------
dir="$work/latin1"
home="$work/home-latin1"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\n' "$token" > "$dir/.scrub-values"
printf 'caf\xe9 %s\n' "$token" > "$dir/latin1.txt"
git -C "$dir" add latin1.txt
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -q 'pattern 1' "$err" && no_secret; then
  ok latin1-file
else
  bad latin1-file "$last_rc" "$out" "$err"
fi

# --- missing transcript folder ----------------------------------------------
# A decoy transcript under HOME must not count. CLAUDE_CONFIG_DIR is empty.
dir="$work/no-transcript"
home="$work/home-no-transcript"
claude="$work/claude-empty"
mkdir -p "$dir" "$home/.claude/projects/demo" "$claude"
: > "$home/.claude/projects/demo/${other_uuid}.jsonl"
new_repo "$dir"
printf '%s\n' "$token" > "$dir/.scrub-values"
printf 'hello another therefore\n' > "$dir/notes.txt"
git -C "$dir" add notes.txt
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -q 'no \*\.jsonl' "$err"; then
  ok missing-transcript-folder
else
  bad missing-transcript-folder "$last_rc" "$out" "$err"
fi

# --- uppercase UUID ----------------------------------------------------------
dir="$work/upper"
home="$work/home-upper"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$uuid"
printf '%s\n' "$token" > "$dir/.scrub-values"
upper=$(printf '%s' "$uuid" | tr '[:lower:]' '[:upper:]')
printf 'see %s\n' "$upper" > "$dir/id.txt"
git -C "$dir" add id.txt
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -q 'REAL SESSION ID: id.txt:1: 11111111...' "$err" && no_secret; then
  ok uppercase-uuid
else
  bad uppercase-uuid "$last_rc" "$out" "$err"
fi

# --- staged, then cleaned in the working tree --------------------------------
dir="$work/cleaned"
home="$work/home-cleaned"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\n' "$token" > "$dir/.scrub-values"
printf 'base\n' > "$dir/notes.txt"
git -C "$dir" add notes.txt
git -C "$dir" -c user.email=privacy-check@example.com -c user.name='Privacy Check' commit -q -m notes
printf 'base\n%s\n' "$token" > "$dir/notes.txt"
git -C "$dir" add notes.txt
printf 'base\n' > "$dir/notes.txt"
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -q 'pattern 1' "$err" && no_secret; then
  ok staged-then-cleaned
else
  bad staged-then-cleaned "$last_rc" "$out" "$err"
fi

# --- partial staging: index is clean, working tree has the token -------------
dir="$work/partial"
home="$work/home-partial"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\n' "$token" > "$dir/.scrub-values"
printf 'base\n' > "$dir/notes.txt"
git -C "$dir" add notes.txt
git -C "$dir" -c user.email=privacy-check@example.com -c user.name='Privacy Check' commit -q -m notes
printf 'base\nstaged line\n' > "$dir/staged-only.txt"
hash=$(git -C "$dir" hash-object -w "$dir/staged-only.txt")
printf 'base\nstaged line\n%s\n' "$token" > "$dir/notes.txt"
git -C "$dir" update-index --cacheinfo "100644,${hash},notes.txt"
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -eq 0 ]] && [[ ! -s "$out" ]] && [[ ! -s "$err" ]]; then
  ok partial-staging
else
  bad partial-staging "$last_rc" "$out" "$err"
fi

# --- non-ASCII filename ------------------------------------------------------
dir="$work/unicode"
home="$work/home-unicode"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\n' "$token" > "$dir/.scrub-values"
name=$(printf 'caf\303\251.txt')
printf '%s\n' "$token" > "$dir/$name"
git -C "$dir" add -- "$name"
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -q 'pattern 1' "$err" && grep -q 'café.txt' "$err" && no_secret; then
  ok non-ascii-filename
else
  bad non-ascii-filename "$last_rc" "$out" "$err"
fi

# --- blank line in .scrub-values must not match every line -------------------
dir="$work/blank"
home="$work/home-blank"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '\n# %s\n\nnomatchpatternXYZ\n' "$token" > "$dir/.scrub-values"
printf 'hello another therefore\n%s sits here\n' "$token" > "$dir/notes.txt"
git -C "$dir" add notes.txt
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -eq 0 ]] && [[ ! -s "$err" ]]; then
  ok blank-line-in-scrub-values
else
  bad blank-line-in-scrub-values "$last_rc" "$out" "$err"
fi

# A file of only blanks and comments is inert and must fail.
dir="$work/blank-only"
home="$work/home-blank-only"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '\n# comment only\n\n' > "$dir/.scrub-values"
printf 'hello\n' > "$dir/notes.txt"
git -C "$dir" add notes.txt
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -q 'no patterns' "$err"; then
  ok blank-only-scrub-values
else
  bad blank-only-scrub-values "$last_rc" "$out" "$err"
fi

# --- notebook-only paths, and the shipped exceptions -------------------------
dir="$work/notebook"
home="$work/home-notebook"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
mkdir -p "$dir/trials" "$dir/product-validation-evals" "$dir/mcp-roundtrip-evals/calibrations" "$dir/deploy"
printf 'lab\n' > "$dir/inbox-smoke.js"
printf 'lab\n' > "$dir/protocol-test.js"
printf 'lab\n' > "$dir/drift-eval.js"
printf 'lab\n' > "$dir/forwarder-runbook.js"
printf 'lab\n' > "$dir/FOO-SPEC.md"
printf 'lab\n' > "$dir/THREAT-MODEL.md"
printf 'lab\n' > "$dir/trials/log.md"
printf 'lab\n' > "$dir/product-validation-evals/x.md"
printf 'lab\n' > "$dir/mcp-roundtrip-evals/calibrations/x.md"
printf 'lab\n' > "$dir/APP-INTERNALS.md"
printf 'lab\n' > "$dir/EXPERIMENT-BRIEF.md"
printf 'lab\n' > "$dir/INTERVIEWS.md"
printf 'lab\n' > "$dir/VALIDATION.md"
printf 'lab\n' > "$dir/WORKER_PROOF.md"
printf 'lab\n' > "$dir/deploy/ACCESS-SETUP.md"
git -C "$dir" add -- inbox-smoke.js protocol-test.js drift-eval.js forwarder-runbook.js FOO-SPEC.md THREAT-MODEL.md trials product-validation-evals mcp-roundtrip-evals APP-INTERNALS.md EXPERIMENT-BRIEF.md INTERVIEWS.md VALIDATION.md WORKER_PROOF.md deploy/ACCESS-SETUP.md
run_check "$dir" "$home" "$claude"
missing_path=0
for path in inbox-smoke.js protocol-test.js drift-eval.js forwarder-runbook.js FOO-SPEC.md THREAT-MODEL.md trials/log.md product-validation-evals/x.md mcp-roundtrip-evals/calibrations/x.md APP-INTERNALS.md EXPERIMENT-BRIEF.md INTERVIEWS.md VALIDATION.md WORKER_PROOF.md deploy/ACCESS-SETUP.md; do
  if ! grep -F -q "NOTEBOOK-ONLY: $path" "$err"; then
    missing_path=1
  fi
done
if [[ "$last_rc" -ne 0 && "$missing_path" -eq 0 ]]; then
  ok notebook-only-path
else
  bad notebook-only-path "$last_rc" "$out" "$err"
fi

dir="$work/shipped"
home="$work/home-shipped"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
for shipped in wake-smoke.js notify-smoke.js capability-probe-smoke.js role-smoke.js envelope-test.js; do
  printf 'runtime\n' > "$dir/$shipped"
done
git -C "$dir" add -- wake-smoke.js notify-smoke.js capability-probe-smoke.js role-smoke.js envelope-test.js
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -eq 0 ]] && [[ ! -s "$err" ]]; then
  ok shipped-smokes-allowed
else
  bad shipped-smokes-allowed "$last_rc" "$out" "$err"
fi

# --- word boundaries: "therefore" must not hide a real match -----------------
dir="$work/bounds"
home="$work/home-bounds"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
printf 'another therefore\n' > "$dir/clean.txt"
printf 'therefore %s left\n' "$pronoun" > "$dir/hit.txt"
git -C "$dir" add clean.txt hit.txt
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -q '^PRONOUN: hit.txt:1: ' "$err" && ! grep -q 'clean.txt' "$err"; then
  ok word-boundaries
else
  bad word-boundaries "$last_rc" "$out" "$err"
fi

# --- clean pass --------------------------------------------------------------
dir="$work/clean"
home="$work/home-clean"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '\n# comment\n%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
name=$(printf 'caf\303\251.txt')
printf 'another therefore\n' > "$dir/notes.txt"
printf 'fixture %s\n' "$uuid" > "$dir/fixture.txt"
printf 'clean\n' > "$dir/$name"
git -C "$dir" add -- notes.txt fixture.txt "$name"
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -eq 0 ]] && [[ ! -s "$out" ]] && [[ ! -s "$err" ]] && no_secret; then
  ok clean-pass
else
  bad clean-pass "$last_rc" "$out" "$err"
fi

printf 'passed %s, failed %s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
