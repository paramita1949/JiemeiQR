# AGENTS.md - QRSCAN Project Agent Rules

## Mandatory Skills
For every programming/development task in this workspace, loading and following these skills is mandatory on every turn (no exceptions):
- `using-superpowers`
- `systematic-debugging`
- `verification-before-completion`

`using-superpowers` is an always-on baseline skill in this repository and must be invoked every time before implementation or debugging work starts.

Use additional skills only when the request clearly matches them. Do not load extra workflows just to appear thorough.

## UI And Design Skills
When the task changes UI, interaction flow, screens, page structure, or visual design, additionally load the relevant skills:
- For Windows UI, load the project skill at .agents/skills/qrscan-desktop-ui/SKILL.md before changing layout; apply its content-width budget, page patterns and responsive verification matrix.
- For every Windows UI addition or correction (including buttons, menus and side panels), also load `ui-ux-pro-max` before implementation, not as an after-the-fact repair. Follow the project skill's approved alignment, content-width and source-anchored interaction rules; use only relevant UX/Flutter guidance.
- `brainstorming` before creative UI work, behavior changes, or new components.
- `web-design-guidelines` when reviewing UI, accessibility, visual quality, or interaction quality.
- `figma` / `figma-implement-design` only when the user provides Figma URLs, node IDs, or asks to match a Figma design.
- `playwright`, `playwright-interactive`, or `agent-browser` when browser/app UI behavior needs visual or flow verification.

## Pencil Design Tools
There is no separate local `pencil` SKILL.md currently confirmed. Treat Pencil as an available design toolset through the `mcp__pencil__` tools.

Use Pencil tools when editing or inspecting `.pen` design files, creating UI mockups, exporting design screenshots, or verifying visual layout:
- `get_editor_state`, `batch_get`, and `snapshot_layout` for reading design state.
- `batch_design` for controlled design edits.
- `get_screenshot` and `export_nodes` for visual verification/export.

Do not use Pencil edits as decoration. Use them only when they clarify or improve an actual screen, flow, or visual decision.

## Working Principles
- Be practical and lightweight. Prefer small, direct changes over broad refactors.
- Do not over-optimize, over-engineer, or add architecture/process that the current app does not need.
- Do not change code just for style, novelty, or theoretical cleanliness.
- Challenge unnecessary requested changes when the current behavior is adequate or the tradeoff is poor.
- Preserve existing user-approved business rules recorded in `.learnings/LEARNINGS.md`.
- Before changing UI or behavior, identify the actual user problem and avoid inventing extra features.

## UI Design Direction

For Windows UI changes, additionally load and follow `.agents/skills/qrscan-desktop-ui/SKILL.md`. Content determines panel width; do not stretch forms or details to fill the screen.
- UI should be human-friendly, clear, and task-oriented.
- Prioritize readable Chinese labels, obvious actions, safe destructive confirmations, and low operator workload.
- Avoid decorative complexity that does not improve warehouse/order/inventory operations.
- Improve design quality through consistency, spacing, hierarchy, and concrete workflow fit, not visual noise.
- For desktop forms and detail panels, available space is not a target width. Bound their width; let real multi-column tables use space. Reflow based on the local content area, preserving drafts and selection.
- Before reporting a Windows UI change complete, record actual panel sizes and breakpoint behavior, test narrow/wide windows and text scaling, and distinguish widget checks from native Windows/DPI visual verification.

## Debugging And Verification
- For bugs or test failures, investigate root cause before fixing.
- Make the smallest change that addresses the verified cause.
- Before claiming completion, run fresh verification when feasible and report the exact command/result.
- If local tooling is missing, use known workspace paths from `.learnings/ERRORS.md` before declaring verification blocked.

## Flutter Toolchain
- Do not assume `flutter` or `dart` are available on `PATH` in this workspace.
- Use `C:\tools\flutter\bin\flutter.bat` for Flutter commands.
- Use `C:\tools\flutter\bin\dart.bat` for Dart commands.
- Typical verification command: `C:\tools\flutter\bin\flutter.bat test` from `flutter_app/`.
- Do not repeatedly search for the Flutter SDK unless `C:\tools\flutter\bin\flutter.bat` is missing or fails.

## Release Workflow
- Finish all requested optimizations and fresh verification before one combined release. Use tool/bump_version.ps1: patch digits are 0–9; after 9 (or a legacy patch above 9), increment minor once and reset patch to 0. Examples: 4.7.9 → 4.8.0; legacy 4.7.72 → 4.8.0. Update CHANGELOG.md, synchronize Windows version, commit release metadata and push main without asking again.
- Keep feature branches local: test and merge them into `main`, then push only `main`.
- For a metadata-only version/changelog release step, do not repeat Flutter tests or analysis that already passed for the same commit.
- Before committing, inspect the exact staged file list and exclude local runtime logs such as `flutter_*.log`.
- Do not build an APK locally unless the user explicitly requests it; the `main` push may trigger the repository release workflow.

### Mandatory push-to-build completion loop
- For every application update, load .agents/skills/jiemei-release/SKILL.md. Complete push → remote SHA confirmation → required cloud checks → native compilation. Stop once the exact-commit native build succeeds for every affected platform; successful git push alone is not compilation success.
- Source: paramita1949/QRJJMM; existing publication destination: Booyong/JIEMEI. Confirm both origin URLs, intended commit SHA, affected platforms, versions and expected workflows before pushing.
- After pushing, read remote main back and require the intended SHA. Diagnose and retry network failures. An authenticated Git API fallback requires identical tested tree/commit SHA, unchanged parent and a non-force main update.
- Match every affected platform run by exact headSha and workflow. Require successful dependency, analysis, test and native-build stages: Windows release build in JIEMEI Windows CI; Build release APK in JIEMEI Android CI & Release. Queued, running, missing, cancelled or skipped required pre-build/build stages remain incomplete. Correlate replacement runs to their actual commits.
- If a run is missing, inspect triggers, paths and permissions; safely dispatch the intended workflow/ref if needed. Never substitute another commit's successful run.
- On dependency, analysis, test or compilation failure, save failed logs, identify the literal source/test site, reproduce where feasible, apply the smallest justified fix, and rerun the failing command plus the applicable CI checks. Do not skip tests, remove requested features or weaken valid checks to make CI green. Commit verified fixes, follow version/changelog rules, push again and bind the new SHA/run. Do not end at push alone.
- Once required compilation succeeds, return without waiting for packaging, publication, update-channel verification or whole-workflow completion. Do not query release assets, obtain download addresses or make HTTP download checks unless the user explicitly requests them. Keep existing workflow publication steps unchanged.
- Final result includes version, exact commit, Actions link and “云端编译成功”; a customer download link is not required. Do not claim publication/download availability without observed evidence, and distinguish any observed downstream publication failure from compilation success. Keep literal outputs, exit statuses and failure/retry evidence local.
- Do not clean Releases, tags or Actions history in either repository or restore actions:write for historical cleanup. Preserve failure evidence.
- If cancellation, missing credentials, external permissions or an unresolvable external outage blocks required pre-build/build work, report the exact blocker and last verified state, request needed intervention and leave compilation completion pending. Never invent success or claim unattended monitoring after ending a turn.
- Documentation/process-only changes require remote SHA confirmation, not an application version bump or unnecessary build. Explicitly report that platform workflows were not triggered; do not claim a new compilation/publication.

## Project Memory
- Use `.learnings/` for durable project memory:
  - `LEARNINGS.md` for user corrections, project conventions, and better practices.
  - `ERRORS.md` for tool failures or unexpected command behavior.
- Promote repeated or high-value learnings into this file only when they are broadly useful.

## Customer-facing release notes
- GitHub release bodies and in-app update notes must use the brief Chinese customer descriptions in RELEASE_NOTES.md, generated by tool/customer_release_notes.py. Do not publish development changelogs, test counts, hashes, source symbols, build/workflow metadata, internal verification or engineering logs in customer release notes.
- State features and user benefits in short bullets. Keep verification evidence local in artifacts; exclude runtime logs from staging.
