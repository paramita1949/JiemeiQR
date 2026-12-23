---
name: jiemei-release
description: Follow QRSCAN Android and Windows build publication, update discovery, and QRJJMM cleanup rules.
---

# JIEMEI release flow

## Repositories

- Source and GitHub Actions workflow repository: `paramita1949/QRJJMM`.
- Customer-facing Android and Windows release destination: `Booyong/JIEMEI`.
- Android version discovery queries the destination Releases API and selects the newest release with an APK asset. Do not use the unfiltered `/releases/latest` endpoint because Windows releases share the repository.
- Windows releases use `windows-v<version>` tags. Android workflow tags use the generated `auto-v<version>-r<run>` form.

## Build and publication sequence

1. Build and verify the platform package in the existing platform workflow.
2. Publish the release and package to `Booyong/JIEMEI`. Do not clean QRJJMM until destination publication and asset upload succeed.
3. After successful publication, remove Releases and their tags from `paramita1949/QRJJMM`, then delete completed Actions workflow runs with paginated GitHub API calls.
4. GitHub does not allow a running workflow to delete its own run. The cleanup step removes completed records; its currently running record remains in the Actions list.
5. Keep GitHub release notes customer-facing and brief, using `tool/customer_release_notes.py` and `RELEASE_NOTES.md`. Keep engineering evidence in local artifacts.

## Credential requirement

Configure the repository secret `JIEMEI_RELEASE_TOKEN` before dispatching either publishing workflow. It needs `contents:write` on `Booyong/JIEMEI`. The workflow built-in `GITHUB_TOKEN` handles cleanup inside QRJJMM and is granted `contents:write` plus `actions:write` for that job. Never print or store the destination token in source files. A publish or cleanup failure must fail the workflow; cleanup must not run before destination publication succeeds.

## Release change checklist

- Inspect the source workflow, updater repository/asset selection, current dirty worktree, and relevant tests before editing.
- Keep Android update selection filtered to APK-bearing releases in the shared destination repository.
- Confirm both platform publication steps target `Booyong/JIEMEI` and cleanup targets only `paramita1949/QRJJMM`.
- Run focused formatter, analyzer, and updater tests when code changes; inspect workflow YAML and shell/PowerShell blocks. Never claim a live release transfer or cleanup unless observed from GitHub.
- Preserve unrelated user changes and exclude runtime logs from release metadata commits.
