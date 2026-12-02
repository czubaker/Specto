# ADR-0065: Fast pull request checks, the full matrix on main

## Status

Accepted. Supersedes the CI described in [`docs/old-ci.md`](../old-ci.md).

## Context

Every push to a pull request ran seven jobs on GitHub's macOS runners:
- unit tests on macOS 26 and 15;
- UI tests on macOS 26 and 15;
- a universal release build;
- SwiftLint and SwiftFormat.

A public repository gets only a few macOS runners at once. The jobs ran for 10 to 23 minutes each,
but waited 30 to 90 minutes for a runner. GitHub cancelled some that waited almost two hours. A pull
request took one and a half to four hours to go green, and the maintainer found the wait
unworkable.

Before pushing, a change already passes the full unit suite (about 4,000 tests in two to three
minutes), SwiftLint and SwiftFormat on the developer's Mac, as `AGENTS.md` requires. The pull request
run mostly repeated that.

## Decision

- **Pull requests** run:
  - SwiftLint 0.65.1 on a Linux runner, in SwiftLint's own image;
  - SwiftFormat 0.63.1 and the unit tests on macOS 26, in one job. SwiftFormat's Linux build timed
    out on its `enumNamespaces` rule for a file it checks in 70 ms on macOS, so it shares the
    macOS runner instead.

  The release build runs only when packaging changes (`Scripts/`, `Package.swift`,
  `Package.resolved`, `Info.plist`, entitlements, the workflow).
- **Pushes to `main`** run everything the old CI ran:
  - unit and UI tests on macOS 26 and 15;
  - the release build and its DMG artifact;
  - lint.
- **The full matrix on a branch**, before merging UI-heavy or macOS 15-sensitive work, is a manual
  run: `gh workflow run tests.yml --ref <branch>`.
- Releases check that `main`'s latest Test Suite and Dev Build runs passed.
- The old workflows are kept verbatim in `docs/old-ci/`, with `docs/old-ci.md`, to bring back by
  copying.

## Consequences

- A pull request needs one macOS runner instead of seven, and is usually green within 15 to 25
  minutes.
- A regression on macOS 15, in the UI tests or in packaging can reach `main`. It shows on `main`'s
  run and is fixed in a follow-up pull request. Releases wait for `main` to be green.
- SwiftLint on Linux could disagree with the macOS SwiftLint used locally. Both run the same version,
  and on this codebase they agreed on the first run.
- A formatting error now fails the macOS 26 unit test job, before the tests run, rather than a
  check of its own.
