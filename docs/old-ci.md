# The CI before 2026-12-02

This is how Specto's GitHub Actions CI worked until ADR-0065 replaced it with fast pull request
checks. It is kept here for a return to this scheme. Exact copies of the four workflow files are in
[`docs/old-ci/`](old-ci/). They are also in git at commit `38f44a42`:

```bash
git show 38f44a42:.github/workflows/tests.yml
```

To bring the old CI back, copy the files over the current ones. Every behavior they had is in
them; nothing else in the repository depended on it.

```bash
cp docs/old-ci/*.yml .github/workflows/
```

## What ran, and when

Every push to a pull request against `main`, and every push to `main`, ran the same seven jobs.
Each job went to a GitHub-hosted macOS runner. Path filters skipped a workflow when no matching
file changed: the Swift workflows ran for Swift, package, plist, entitlements, `Sources/`,
`Scripts/` and `Tests/` changes. Each workflow cancelled its own earlier run on the same branch
(`concurrency` with `cancel-in-progress`).

| Workflow | Job | Runner | Timeout | What it did |
|---|---|---|---|---|
| `tests.yml` (Test Suite) | macOS Unit Tests (macos-26) | macos-26 | 20 min | `swift test -q --skip SpectoUITests --disable-xctest --no-parallel` |
| | macOS Unit Tests (macos-15) | macos-15 | 20 min | The same, on Sequoia, for the macOS 15 fallback paths |
| | macOS UI Tests (macos-26) | macos-26 | 30 min | Packaged a debug build (`Scripts/build-app.sh debug`, ad-hoc signed), verified it, installed it in `/Applications`, ran `SpectoUITests.xcodeproj` with `xcodebuild test`, and uploaded the `.xcresult` on failure |
| | macOS UI Tests (macos-15) | macos-15 | 30 min | The same on Sequoia, without the Icon Composer assets (`SPECTO_SKIP_MAIN_ASSETS=1`) |
| `lint.yml` (Lint & Format) | SwiftLint | macos-26 | 10 min | `brew install swiftlint` (latest), then `swiftlint lint --strict` |
| | SwiftFormat | macos-26 | 10 min | Pinned SwiftFormat 0.63.1 (checksum-verified download), then `swiftformat --lint .` |
| `dev-build.yml` (Dev Build) | build | macos-26 | 30 min | A universal release build (`Scripts/build-app.sh release`, `0.0.0-dev.<sha>`), verified, put in a DMG; the DMG was kept as a 30-day artifact for pushes to `main` |
| `api-explorer.yml` (API Explorer) | Build and smoke-test API Explorer | macos-26 | 15 min | Only when `Sources/APIExplorer/`, `Package.swift` or `Package.resolved` changed |

The Swift jobs chose the newest Xcode 26.x on the runner and cached SwiftPM's repository cache, keyed
by `Package.resolved`. CodeRabbit reviewed each pull request on its own; it isn't a workflow.
`main` had no branch protection or required checks.

## How long it took

Measured on czubaker/Specto#11 (2026-12-01), a typical Swift change:

| Job | Waited for a runner | Ran |
|---|---|---|
| macOS Unit Tests (macos-26) | 45 min | 11 min |
| macOS Unit Tests (macos-15) | 42 min | 9 min |
| macOS UI Tests (macos-26) | 29 min | 23 min |
| macOS UI Tests (macos-15) | 88 min | 21 min |
| build | 52 min | 16 min |
| SwiftLint | 7 min | under 1 min |
| SwiftFormat | 18 min | under 1 min |

The jobs themselves took 10 to 23 minutes. The wait was the problem: a public repository gets only
a few macOS runners at once, and seven macOS jobs per push piled up. With six pull requests open
that day, about forty macOS jobs shared the queue. GitHub cancelled some after almost two hours
without a runner, and they had to be re-run by hand. A pull request took one and a half to four
hours to go green.

## What it was good at

- Both supported macOS versions (15.4 and 26) were tested before every merge, including the UI
  tests, which exercise the Liquid Glass and Sequoia fallback paths.
- Packaging (`build-app.sh release`, universal binary) was checked on every pull request, so a
  broken bundle never reached `main`.
