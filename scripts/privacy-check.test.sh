#!/bin/bash
# Fixture tests for scripts/privacy-check.sh. Planted values are invented here.
# The script under test is copied into a temporary git repository.
set -euo pipefail
export LC_ALL=C

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
token='zzexampletoken'
uuid='11111111-2222-4333-8444-555555555555'
dashless='11111111222243338444555555555555'
near_hex='0123456789abcdeffedcba9876543210'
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

# A missing UTF-8 locale warns and still exits 0. That line is not a finding.
stderr_clean() {
  local extra
  extra=$(grep -v -x 'WARN: C.UTF-8 is unavailable; case-insensitive matching covers ASCII only' "$err" || true)
  [[ -z "$extra" ]]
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
if [[ "$last_rc" -ne 0 ]] && grep -q 'REAL SESSION ID: id.txt:1: 11111111...' "$err" && [[ "$(grep -c 'REAL SESSION ID:' "$err")" -eq 1 ]] && no_secret; then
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
if [[ "$last_rc" -eq 0 ]] && [[ ! -s "$out" ]] && stderr_clean; then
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
if [[ "$last_rc" -eq 0 ]] && stderr_clean; then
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
if [[ "$last_rc" -eq 0 ]] && stderr_clean; then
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
if [[ "$last_rc" -eq 0 ]] && [[ ! -s "$out" ]] && stderr_clean && no_secret; then
  ok clean-pass
else
  bad clean-pass "$last_rc" "$out" "$err"
fi

# --- mixed-case scrub value --------------------------------------------------
dir="$work/mixed-case"
home="$work/home-mixed-case"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
mixed='zzfakeowner'
mixed_hit='ZZFakeOwner'
printf '%s\n' "$mixed" > "$dir/.scrub-values"
printf 'owner %s\n' "$mixed_hit" > "$dir/notes.txt"
git -C "$dir" add notes.txt
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -q 'PRIVACY: notes.txt:1: pattern 1' "$err" && ! grep -F -e "$mixed" -e "$mixed_hit" "$out" "$err"; then
  ok mixed-case-scrub-value
else
  bad mixed-case-scrub-value "$last_rc" "$out" "$err"
fi

# --- capitalized pronoun and a capitalized residue phrase --------------------
dir="$work/cap-pronoun"
home="$work/home-cap-pronoun"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
she_cap=$(printf '\x53\x68\x65')
his_cap=$(printf '\x48\x49\x53')
printf '%s left\n%s\nTHIS history\n' "$she_cap" "$his_cap" > "$dir/caps.txt"
git -C "$dir" add caps.txt
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -q '^PRONOUN: caps.txt:1: ' "$err" && grep -q '^PRONOUN: caps.txt:2: ' "$err" && ! grep -q 'caps.txt:3:' "$err"; then
  ok capitalized-pronoun
else
  bad capitalized-pronoun "$last_rc" "$out" "$err"
fi

dir="$work/cap-residue"
home="$work/home-cap-residue"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
residue_cap=$(printf '\x54\x68\x65\x79 \x6f\x70\x65\x6e\x73')
printf '%s today\n' "$residue_cap" > "$dir/residue.txt"
git -C "$dir" add residue.txt
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -q '^RESIDUE: residue.txt:1$' "$err"; then
  ok capitalized-residue
else
  bad capitalized-residue "$last_rc" "$out" "$err"
fi

# --- CRLF and a leading UTF-8 BOM must not silence a pattern -----------------
dir="$work/crlf"
home="$work/home-crlf"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\r\n' "$token" > "$dir/.scrub-values"
printf 'see %s\n' "$token" > "$dir/notes.txt"
git -C "$dir" add notes.txt
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -q 'pattern 1' "$err" && no_secret; then
  ok crlf-scrub-values
else
  bad crlf-scrub-values "$last_rc" "$out" "$err"
fi

dir="$work/bom"
home="$work/home-bom"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '\357\273\277%s\n' "$token" > "$dir/.scrub-values"
printf 'see %s\n' "$token" > "$dir/notes.txt"
git -C "$dir" add notes.txt
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -q 'pattern 1' "$err" && no_secret; then
  ok bom-scrub-values
else
  bad bom-scrub-values "$last_rc" "$out" "$err"
fi

# --- a scrub value in a path is a hit, and the path is not printed -----------
dir="$work/path-secret"
home="$work/home-path-secret"
claude="$home/cfg"
mkdir -p "$dir/kept" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\n' "$token" > "$dir/.scrub-values"
printf 'clean\n' > "$dir/kept/${token}.txt"
git -C "$dir" add -- "kept/${token}.txt"
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -q 'path redacted (pattern 1)' "$err" && no_secret; then
  ok path-scrub-value
else
  bad path-scrub-value "$last_rc" "$out" "$err"
fi

dir="$work/path-notebook"
home="$work/home-path-notebook"
claude="$home/cfg"
mkdir -p "$dir/trials" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\n' "$token" > "$dir/.scrub-values"
printf 'lab\n' > "$dir/trials/${token}.md"
git -C "$dir" add -- "trials/${token}.md"
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -F -q 'NOTEBOOK-ONLY: path redacted (pattern 1)' "$err" && grep -F -q 'path redacted (pattern 1)' "$err" && no_secret; then
  ok notebook-path-redacted
else
  bad notebook-path-redacted "$last_rc" "$out" "$err"
fi

# --- notebook directories beat basename exemptions ---------------------------
dir="$work/roundtrip"
home="$work/home-roundtrip"
claude="$home/cfg"
mkdir -p "$dir/mcp-roundtrip-evals" "$dir/trials" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
printf 'lab\n' > "$dir/mcp-roundtrip-evals/run.js"
printf 'runtime\n' > "$dir/trials/wake-smoke.js"
git -C "$dir" add -- mcp-roundtrip-evals/run.js trials/wake-smoke.js
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -F -q 'NOTEBOOK-ONLY: mcp-roundtrip-evals/run.js' "$err" && grep -F -q 'NOTEBOOK-ONLY: trials/wake-smoke.js' "$err"; then
  ok notebook-directory-before-basename
else
  bad notebook-directory-before-basename "$last_rc" "$out" "$err"
fi

# --- a path that starts with a stage number is the file, not a stage --------
dir="$work/stage-name"
home="$work/home-stage-name"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\n' "$token" > "$dir/.scrub-values"
printf 'see %s\n' "$token" > "$dir/0:README.md"
git -C "$dir" add -- "0:README.md"
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -q 'PRIVACY: 0:README.md:1: pattern 1' "$err" && no_secret; then
  ok stage-number-filename
else
  bad stage-number-filename "$last_rc" "$out" "$err"
fi

# --- a gitlink (mode 160000) is not a blob -----------------------------------
dir="$work/submodule"
home="$work/home-submodule"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
head_oid=$(git -C "$dir" rev-parse HEAD)
git -C "$dir" update-index --add --cacheinfo "160000,${head_oid},vendor/lib"
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -eq 0 ]] && [[ ! -s "$out" ]] && stderr_clean; then
  ok skip-submodule
else
  bad skip-submodule "$last_rc" "$out" "$err"
fi

# --- an unreadable blob names the path ---------------------------------------
dir="$work/unreadable"
home="$work/home-unreadable"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
tree_oid=$(git -C "$dir" rev-parse 'HEAD^{tree}')
git -C "$dir" update-index --add --cacheinfo "100644,${tree_oid},gone.txt"
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -F -q 'cannot read staged content: gone.txt' "$err"; then
  ok unreadable-blob-names-path
else
  bad unreadable-blob-names-path "$last_rc" "$out" "$err"
fi

# --- a pattern that matches the empty string is rejected ---------------------
dir="$work/empty-pat"
home="$work/home-empty-pat"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf 'q*\n' > "$dir/.scrub-values"
printf 'hello\n' > "$dir/notes.txt"
git -C "$dir" add notes.txt
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -q 'pattern 1 matches the empty string' "$err"; then
  ok empty-string-pattern
else
  bad empty-string-pattern "$last_rc" "$out" "$err"
fi

# --- a symlink replaced by a regular file is a type change (T) --------------
dir="$work/type-change"
home="$work/home-type-change"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\n' "$token" > "$dir/.scrub-values"
ln -s README.md "$dir/was-link.txt"
git -C "$dir" add was-link.txt
git -C "$dir" -c user.email=privacy-check@example.com -c user.name='Privacy Check' commit -q -m link
rm "$dir/was-link.txt"
printf 'see %s\n' "$token" > "$dir/was-link.txt"
git -C "$dir" add was-link.txt
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -q 'PRIVACY: was-link.txt:1: pattern 1' "$err" && no_secret; then
  ok type-change-symlink-to-file
else
  bad type-change-symlink-to-file "$last_rc" "$out" "$err"
fi

dir="$work/type-change-trials"
home="$work/home-type-change-trials"
claude="$home/cfg"
mkdir -p "$dir/trials" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
ln -s ../README.md "$dir/trials/note.md"
git -C "$dir" add trials/note.md
git -C "$dir" -c user.email=privacy-check@example.com -c user.name='Privacy Check' commit -q -m link
rm "$dir/trials/note.md"
printf 'lab\n' > "$dir/trials/note.md"
git -C "$dir" add trials/note.md
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -F -q 'NOTEBOOK-ONLY: trials/note.md' "$err"; then
  ok type-change-trials-notebook
else
  bad type-change-trials-notebook "$last_rc" "$out" "$err"
fi

# --- CR-only line endings must stay separate patterns ------------------------
dir="$work/cr-only"
home="$work/home-cr-only"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\r%s' "$token" 'nomatchpatternXYZ' > "$dir/.scrub-values"
printf 'see %s\n' "$token" > "$dir/notes.txt"
git -C "$dir" add notes.txt
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -q 'PRIVACY: notes.txt:1: pattern 1' "$err" && no_secret; then
  ok cr-only-scrub-values
else
  bad cr-only-scrub-values "$last_rc" "$out" "$err"
fi

# --- notebook directory names are matched without case -----------------------
dir="$work/trials-case"
home="$work/home-trials-case"
claude="$home/cfg"
mkdir -p "$dir/Trials" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
printf 'lab\n' > "$dir/Trials/x"
git -C "$dir" add -- Trials/x
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -F -q 'NOTEBOOK-ONLY: Trials/x' "$err"; then
  ok notebook-path-case
else
  bad notebook-path-case "$last_rc" "$out" "$err"
fi

# --- non-ASCII case fold when a UTF-8 locale exists -------------------------
dir="$work/utf8-case"
home="$work/home-utf8-case"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
folded='zzfaçade'
folded_hit='ZZFAÇADE'
printf '%s\n' "$folded" > "$dir/.scrub-values"
printf 'owner %s\n' "$folded_hit" > "$dir/notes.txt"
git -C "$dir" add notes.txt
run_check "$dir" "$home" "$claude"
if LC_ALL=C.UTF-8 locale >/dev/null 2>&1; then
  if [[ "$last_rc" -ne 0 ]] && grep -q 'PRIVACY: notes.txt:1: pattern 1' "$err" && ! grep -F -e "$folded" -e "$folded_hit" "$out" "$err"; then
    ok non-ascii-case-fold
  else
    bad non-ascii-case-fold "$last_rc" "$out" "$err"
  fi
else
  if [[ "$last_rc" -eq 0 ]] && grep -q 'WARN: C.UTF-8 is unavailable' "$err" && ! grep -q 'PRIVACY:' "$err"; then
    ok non-ascii-case-fold
  else
    bad non-ascii-case-fold "$last_rc" "$out" "$err"
  fi
fi

# --- a real session id in a path is redacted, not printed -------------------
dir="$work/path-session"
home="$work/home-path-session"
claude="$home/cfg"
mkdir -p "$dir/kept" "$home"
new_repo "$dir"
seed_transcript "$claude" "$uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
printf 'clean\n' > "$dir/kept/${uuid}.txt"
git -C "$dir" add -- "kept/${uuid}.txt"
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -F -q 'path redacted (session id)' "$err" && ! grep -F -q '11111111...' "$err" && no_secret; then
  ok path-session-id
else
  bad path-session-id "$last_rc" "$out" "$err"
fi

dir="$work/path-session-upper"
home="$work/home-path-session-upper"
claude="$home/cfg"
mkdir -p "$dir/kept" "$home"
new_repo "$dir"
seed_transcript "$claude" "$uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
upper=$(printf '%s' "$uuid" | tr '[:lower:]' '[:upper:]')
printf 'clean\n' > "$dir/kept/${upper}.txt"
git -C "$dir" add -- "kept/${upper}.txt"
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -F -q 'path redacted (session id)' "$err" && no_secret; then
  ok path-session-id-uppercase
else
  bad path-session-id-uppercase "$last_rc" "$out" "$err"
fi

dir="$work/path-session-notebook"
home="$work/home-path-session-notebook"
claude="$home/cfg"
mkdir -p "$dir/trials/${uuid}" "$home"
new_repo "$dir"
seed_transcript "$claude" "$uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
printf '%s left\n' "$pronoun" > "$dir/trials/${uuid}/note.txt"
git -C "$dir" add -- "trials/${uuid}/note.txt"
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -F -q 'path redacted (session id)' "$err" && grep -F -q 'NOTEBOOK-ONLY: path redacted (session id)' "$err" && grep -F -q 'PRONOUN: path redacted (session id):1: ' "$err" && no_secret; then
  ok path-session-id-hides-later-lines
else
  bad path-session-id-hides-later-lines "$last_rc" "$out" "$err"
fi

# --- a UUID that is not a transcript id is shortened in report lines --------
dir="$work/path-uuid-short"
home="$work/home-path-uuid-short"
claude="$home/cfg"
mkdir -p "$dir/trials" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
printf 'lab\n' > "$dir/trials/${uuid}.md"
git -C "$dir" add -- "trials/${uuid}.md"
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -F -q 'NOTEBOOK-ONLY: trials/11111111....md' "$err" && ! grep -F -q 'path redacted (session id)' "$err" && no_secret; then
  ok path-uuid-shortened
else
  bad path-uuid-shortened "$last_rc" "$out" "$err"
fi

dir="$work/path-uuid-privacy"
home="$work/home-path-uuid-privacy"
claude="$home/cfg"
mkdir -p "$dir/kept" "$home"
new_repo "$dir"
seed_transcript "$claude" "$uuid"
printf '%s\n' "$token" > "$dir/.scrub-values"
printf 'see %s\n' "$token" > "$dir/kept/${other_uuid}.txt"
git -C "$dir" add -- "kept/${other_uuid}.txt"
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -F -q 'PRIVACY: kept/00000000....txt:1: pattern 1' "$err" && ! grep -F -e "$other_uuid" "$out" "$err" && no_secret; then
  ok path-uuid-shortened-on-privacy-line
else
  bad path-uuid-shortened-on-privacy-line "$last_rc" "$out" "$err"
fi

# --- an escaped literal with "." and "+" matches that value -----------------
dir="$work/escaped-literal"
home="$work/home-escaped-literal"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$other_uuid"
printf '%s\n' 'jo\.doe\+tag@example\.com' > "$dir/.scrub-values"
printf 'to jo.doe+tag@example.com\n' > "$dir/hit.txt"
printf 'to joXdoeetag@exampleXcom\n' > "$dir/miss.txt"
git -C "$dir" add -- hit.txt miss.txt
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -F -q 'PRIVACY: hit.txt:1: pattern 1' "$err" && ! grep -F -q 'miss.txt' "$err"; then
  ok escaped-literal-dot-plus
else
  bad escaped-literal-dot-plus "$last_rc" "$out" "$err"
fi

# A session id with a slash where a dash was must still redact the path.
no_session_leak() {
  ! grep -F -e "$dashless" -e "$(printf '%s' "$dashless" | tr '[:lower:]' '[:upper:]')" -e '555555555555' "$out" "$err"
}

dir="$work/path-split-dash"
home="$work/home-path-split-dash"
claude="$home/cfg"
mkdir -p "$dir/kept/11111111-2222/4333-8444-555555555555" "$home"
new_repo "$dir"
seed_transcript "$claude" "$uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
printf 'clean\n' > "$dir/kept/11111111-2222/4333-8444-555555555555/f.md"
git -C "$dir" add -- "kept/11111111-2222/4333-8444-555555555555/f.md"
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -F -q 'path redacted (session id)' "$err" && ! grep -F -q '11111111...' "$err" && no_session_leak && no_secret; then
  ok path-session-id-split-at-dash
else
  bad path-session-id-split-at-dash "$last_rc" "$out" "$err"
fi

# The slash falls inside a hex group, not on a dash.
dir="$work/path-split-group"
home="$work/home-path-split-group"
claude="$home/cfg"
mkdir -p "$dir/kept/11111111-22/22-4333-8444-555555555555" "$home"
new_repo "$dir"
seed_transcript "$claude" "$uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
printf 'clean\n' > "$dir/kept/11111111-22/22-4333-8444-555555555555/f.md"
git -C "$dir" add -- "kept/11111111-22/22-4333-8444-555555555555/f.md"
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -F -q 'path redacted (session id)' "$err" && ! grep -F -q '11111111...' "$err" && no_session_leak && no_secret; then
  ok path-session-id-split-mid-group
else
  bad path-session-id-split-mid-group "$last_rc" "$out" "$err"
fi

dir="$work/path-nodash"
home="$work/home-path-nodash"
claude="$home/cfg"
mkdir -p "$dir/kept" "$home"
new_repo "$dir"
seed_transcript "$claude" "$uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
printf 'clean\n' > "$dir/kept/${dashless}.txt"
git -C "$dir" add -- "kept/${dashless}.txt"
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -F -q 'path redacted (session id)' "$err" && ! grep -F -q '11111111...' "$err" && no_session_leak && no_secret; then
  ok path-session-id-nodash
else
  bad path-session-id-nodash "$last_rc" "$out" "$err"
fi

dir="$work/path-nodash-upper"
home="$work/home-path-nodash-upper"
claude="$home/cfg"
mkdir -p "$dir/kept" "$home"
new_repo "$dir"
seed_transcript "$claude" "$uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
upper_hex=$(printf '%s' "$dashless" | tr '[:lower:]' '[:upper:]')
printf 'clean\n' > "$dir/kept/${upper_hex}.txt"
git -C "$dir" add -- "kept/${upper_hex}.txt"
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -F -q 'path redacted (session id)' "$err" && no_session_leak && no_secret; then
  ok path-session-id-nodash-uppercase
else
  bad path-session-id-nodash-uppercase "$last_rc" "$out" "$err"
fi

# 32 hex that is not a transcript id is not a session finding.
dir="$work/path-near"
home="$work/home-path-near"
claude="$home/cfg"
mkdir -p "$dir/kept" "$home"
new_repo "$dir"
seed_transcript "$claude" "$uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
printf 'clean\n' > "$dir/kept/${near_hex}.txt"
git -C "$dir" add -- "kept/${near_hex}.txt"
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -eq 0 ]] && [[ ! -s "$out" ]] && stderr_clean && ! grep -F -q 'path redacted (session id)' "$err"; then
  ok path-session-id-nodash-near-miss
else
  bad path-session-id-nodash-near-miss "$last_rc" "$out" "$err"
fi

# File text: 32 hex, a slash inside the id, and a 32-hex near miss.
dir="$work/body-nodash"
home="$work/home-body-nodash"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
printf 'see %s\n' "$dashless" > "$dir/id.txt"
git -C "$dir" add id.txt
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -F -q 'REAL SESSION ID: id.txt:1: 11111111...' "$err" && [[ "$(grep -c 'REAL SESSION ID:' "$err")" -eq 1 ]] && no_session_leak && no_secret; then
  ok body-session-id-nodash
else
  bad body-session-id-nodash "$last_rc" "$out" "$err"
fi

dir="$work/body-split"
home="$work/home-body-split"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
printf 'see 11111111-22/22-4333-8444-555555555555\n' > "$dir/id.txt"
git -C "$dir" add id.txt
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -ne 0 ]] && grep -F -q 'REAL SESSION ID: id.txt:1: 11111111...' "$err" && no_session_leak && no_secret; then
  ok body-session-id-split
else
  bad body-session-id-split "$last_rc" "$out" "$err"
fi

dir="$work/body-near"
home="$work/home-body-near"
claude="$home/cfg"
mkdir -p "$dir" "$home"
new_repo "$dir"
seed_transcript "$claude" "$uuid"
printf '%s\n' 'nomatchpatternXYZ' > "$dir/.scrub-values"
printf 'see %s\n' "$near_hex" > "$dir/id.txt"
git -C "$dir" add id.txt
run_check "$dir" "$home" "$claude"
if [[ "$last_rc" -eq 0 ]] && [[ ! -s "$out" ]] && stderr_clean && ! grep -F -q 'REAL SESSION ID:' "$err"; then
  ok body-session-id-near-miss
else
  bad body-session-id-near-miss "$last_rc" "$out" "$err"
fi

printf 'passed %s, failed %s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
