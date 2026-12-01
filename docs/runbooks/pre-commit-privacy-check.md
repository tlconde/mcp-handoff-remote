# Pre-commit privacy check

Run `scripts/privacy-check.sh` from the repository root after `git add` and before `git commit`.

The script reads `.scrub-values`. That file is gitignored, must exist, and must be non-empty. Put one extended regular expression per line. Names, machine names, and other private identifiers belong only in that file. Do not copy them into the script, this runbook, or a commit.

The script looks at staged files only:

1. It matches each staged file against `.scrub-values`.
2. It flags a UUID when a transcript file with that id is present in the local Claude projects directory.
3. It reports gendered third-person pronouns, and a few broken phrases left by an earlier mechanical replacement. Fix each sentence by hand. The script does not rewrite text.

No output and an exit code of 0 means the staged files passed. Any report exits 1. A missing or empty `.scrub-values` fails immediately: a check that scans nothing must not report success.

## Ownership table

This checklist is what enforces the ownership table from `docs/adr/0002-ship-plugin-not-lab.md`. Nothing in the tree fails the commit automatically when a lab file comes back. `.gitignore` only blocks a future add.

Runtime files are owned here and mirror out to the lab notebook. Proof files, design specs, trials, evaluation receipts, and pitch material stay in the notebook.

Owned here: `handoff-core.js`, `handoff-tools.js`, `handoff-daemon.js`, `handoff-contract.js`, `handoff-relay.js`, `handoff-jwt.js`, `handoff-tool-schemas.js`, `mcp-handoff.js`, `server.js`, `bin/`, `hooks/`, `plugin.json`, and `mcp.json`.

Not here: `*-smoke.js`, `protocol-test.js`, `drift-eval.js`, `forwarder-runbook.js`, `*-SPEC.md`, `THREAT-MODEL.md`, trials, calibration receipts, pitch notes, and the personal deploy runbook.

A proof that exists only in the notebook is correct. Do not copy it back into this repository.
