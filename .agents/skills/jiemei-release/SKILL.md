---
name: jiemei-release
description: Verify QRSCAN updates through the exact-commit cloud build; stop at successful compilation without requiring download links.
---

# JIEMEI update workflow

## Identity and preparation
- Source/Actions: paramita1949/QRJJMM. Both origin URLs must use QRJJMM. Existing workflows publish to Booyong/JIEMEI; do not change their publication behavior for this simplified reporting rule.
- Record intended SHA, affected platforms and versions. Follow AGENTS.md version/changelog/customer-note rules, verify relevant source, inspect staged files, preserve unrelated work and exclude runtime logs.

## Completion boundary
- Stop once the exact-commit native build succeeds for every affected platform, with its required dependency, analysis and test stages successful.
- Windows: JIEMEI Windows CI / Windows release build. Android: JIEMEI Android CI & Release / Build release APK. Match both workflow and headSha; another commit's success is not evidence.
- Do not wait for packaging, publication, update-channel checks or the overall workflow to finish after successful compilation. Do not query release assets, obtain download addresses or make HTTP download checks unless the user explicitly requests publication/download verification.
- Report version, exact commit, Actions link and “云端编译成功”. Do not claim “已发布” or “可下载安装” without separate observed evidence. If a later publication stage fails, distinguish it from the successful build; publication is not this task's completion gate.

## Required sequence
1. Push only main and read remote main back to confirm the intended SHA. Push alone is not compilation success. Retry network errors; any Git API fallback must preserve the tested commit and parent and update main without force.
2. Find each affected platform's exact-SHA workflow and inspect its steps until the compilation boundary above is reached. Missing, queued, running, cancelled or skipped required pre-build/build stages remain incomplete. If a run is missing, inspect triggers/paths/permissions and safely dispatch the intended ref when needed.
3. On dependency, analysis, test or compilation failure, save failed logs, identify the owning source/test, reproduce where feasible and apply the smallest justified fix. Rerun the failing command and applicable CI checks; do not skip tests or weaken valid assertions. Commit verified corrections, push and bind the new SHA/run.
4. Return as soon as the compilation boundary is met. Keep commands, literal outputs, statuses and failure/retry evidence local; no customer download link is required.

## Concrete commands
- Local SHA: git rev-parse HEAD.
- Remote SHA: gh api repos/paramita1949/QRJJMM/git/ref/heads/main --jq .object.sha.
- Inventory: gh run list --repo paramita1949/QRJJMM --json databaseId,headSha,workflowName,status,conclusion,url. Match exact SHA plus expected platform.
- Poll build steps: gh run view RUN_ID --repo paramita1949/QRJJMM --json headSha,status,conclusion,jobs,url. Inspect the required steps, not just the whole-run status; gh run watch waits for downstream publication and is not required. A CLI/network error is not proof of compilation failure.
- Failure logs: gh run view RUN_ID --repo paramita1949/QRJJMM --log-failed. Read the owning test/source and actual workflow command before edits.

## Limits
- Documentation/process-only changes require remote SHA confirmation, not a version bump or unnecessary build. State when no platform workflow was triggered; do not claim a new compilation. Metadata-only steps do not repeat already-passed Flutter tests/analysis.
- No local APK build unless explicitly requested. Never print/store tokens. Keep customer notes brief and Chinese via tool/customer_release_notes.py; no engineering logs in customer notes.
- Preserve Releases, tags, Actions history and failure evidence; never restore actions:write for historical cleanup.
- If required pre-build/build work is blocked by cancellation, credentials, permissions or an unresolvable external outage, report the exact blocker and last verified state. Do not invent success or claim unattended monitoring after ending a turn.
