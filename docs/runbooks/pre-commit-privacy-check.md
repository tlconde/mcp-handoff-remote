# Pre-commit privacy check

Run `scripts/privacy-check.sh` from the repository root after `git add` and before `git commit`.

Opt in to the git hooks with `git config core.hooksPath .githooks`. `.githooks/pre-commit` runs the check before a commit. `.githooks/pre-merge-commit` runs the same script; `git merge` does not run `pre-commit`.

The script reads `.scrub-values`. That file is gitignored, must exist, and must be non-empty. Put one extended regular expression per line. Blank lines and lines that start with `#`, after optional spaces, are comments and are ignored. A pattern that starts with `#` has to be written `[#]`, not `\#`. GNU grep 3.8 and newer warns "stray \ before #" for that backslash, and the warning is printed for every file, so a clean pass is no longer silent. Patterns are extended regular expressions, so a literal value needs its metacharacters escaped, for example `jo\.doe\+tag@example\.com`. Trailing spaces are kept. A leading UTF-8 BOM is stripped. CRLF and a CR-only line ending are turned into newlines before a line is used. Matching is case-insensitive. The script uses `C.UTF-8` when that locale is installed, so letters outside ASCII fold. If it is not installed, the script warns and folds ASCII only. A pattern that can match the empty string is rejected. UTF-16 files are not scanned. Names, machine names, and other private identifiers belong only in that file. Do not copy them into the script, this runbook, or a commit.

The script looks at staged blobs only. It does not read unstaged working-tree edits.

1. It matches each staged blob against `.scrub-values` and reports `file:line` plus the pattern number. It matches each staged path the same way. A path hit is reported as `path redacted (pattern N)`, and that form replaces the path on the other lines for that file.
2. It flags a UUID when a lowercase transcript file with that id is present under `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects`. The report shows `file:line` and a truncated id. The same lookup runs on each staged path. A path hit is reported as `path redacted (session id)`, and that form replaces the path on the other lines for that file. Any other UUID-looking path segment is shortened in report lines, so a full id is never printed. A projects directory with no `*.jsonl` files fails the check.
3. It reports gendered third-person pronouns, using word boundaries, and a few broken phrases left by an earlier mechanical replacement. Fix each sentence by hand. The script does not rewrite text.

No output and an exit code of 0 means the staged files passed. Any report exits 1. A missing or empty `.scrub-values`, a pattern grep cannot compile, a pattern that matches the empty string, or a pattern list that is only blanks and comments fails immediately.

Fixture tests: `bash scripts/privacy-check.test.sh` from the repository root. This repository's CI does not run shell tests, so run that script locally before pushing a change to the check.

## Ownership table

This checklist is what enforces the ownership table from `docs/adr/0002-ship-plugin-not-lab.md`. The script fails the commit when a staged path is notebook-only. `.gitignore` also blocks a future add.

Runtime files are owned here and mirror out to the lab notebook. Proof files, design specs, trials, evaluation receipts, and pitch material stay in the notebook.

Owned here: `handoff-core.js`, `handoff-tools.js`, `handoff-daemon.js`, `handoff-contract.js`, `handoff-relay.js`, `handoff-jwt.js`, `handoff-tool-schemas.js`, `mcp-handoff.js`, `server.js`, `bin/`, `hooks/`, `plugin.json`, `mcp.json`, `wake-smoke.js`, `notify-smoke.js`, `capability-probe-smoke.js`, and `role-smoke.js`.

Not here: other `*-smoke.js`, `protocol-test.js`, `drift-eval.js`, `forwarder-runbook.js`, `*-SPEC.md`, `THREAT-MODEL.md`, `trials/`, `mcp-roundtrip-evals/`, `product-validation-evals/`, `APP-INTERNALS.md`, `EXPERIMENT-BRIEF.md`, `INTERVIEWS.md`, `VALIDATION.md`, `WORKER_PROOF.md`, and `deploy/ACCESS-SETUP.md`. A notebook directory wins over a shipped basename, so `trials/wake-smoke.js` is notebook-only.

The four platform-sensitive smokes are runtime proofs and stay in this repository. `envelope-test.js` is not part of this tree; the script still allows that filename so it is not treated as a notebook-only proof. Do not copy notebook-only proofs back here.
