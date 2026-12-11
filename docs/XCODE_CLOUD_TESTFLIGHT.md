# Xcode Cloud → TestFlight — audit (Sundial)

Audit record. The short canonical summary already in this repo is
[`docs/testflight.md`](testflight.md); this file records what was
checked against the committed tree and what still has to be verified
in App Store Connect (ASC). No scripts were rewritten — none was
found broken.

## Existing setup (traced in the committed tree)

| Item | Value |
|---|---|
| Project spec | `ios/project.yml`, project name `SundialMobile`; the `.xcodeproj` is generated, not committed |
| App target | `SundialMobile` (application, iOS 17.0), sources `ios/Sources` + `ios/Resources`, depends on the local `SundialCore` package (`path: ../`) |
| Scheme | **`SundialMobile`** — declared on the target as `scheme: {}` in `project.yml` so XcodeGen emits a shared scheme Xcode Cloud can use |
| Bundle ID | `dev.sanchit.sundial.mobile` |
| Version | `MARKETING_VERSION: "0.1.0"`, `CURRENT_PROJECT_VERSION: "1"` |
| Signing | `CODE_SIGN_STYLE: Automatic`, `DEVELOPMENT_TEAM: 6FBCL8RW44` — Xcode Cloud signs with cloud-managed certificates for this team (comment in `project.yml`) |
| Export compliance | `ITSAppUsesNonExemptEncryption: false` in the generated Info.plist properties, so internal builds skip the question |

## Script audit (paths/commands still match the layout)

- `ios/ci_scripts/ci_post_clone.sh` (executable, `#!/bin/sh`,
  `set -eu`; passes `sh -n`): `brew install xcodegen`, then
  `cd "$CI_PRIMARY_REPOSITORY_PATH/ios"` and `xcodegen generate`.
  Correct for this layout — `ios/` is where `project.yml` lives
  and where `SundialMobile.xcodeproj` is generated, and
  `ci_scripts/` sits adjacent to that generated project. The brew
  install is unconditional (unlike the brew-guarded variant now used
  for showday); it matches the working sundial precedent, so it was
  left alone under audit-only scope. If a future runner lacks brew,
  this line is the place it would fail.
- `ios/ci_scripts/ci_pre_xcodebuild.sh` (executable, `#!/bin/sh`,
  `set -eu`; passes `sh -n`): on `archive` actions only, seds
  `CURRENT_PROJECT_VERSION = <digits>;` to `$CI_BUILD_NUMBER` in
  `SundialMobile.xcodeproj/project.pbxproj`. Build-number handling
  is sound: `project.yml` carries the numeric literal `"1"`, so the
  generated pbxproj contains the numeric literal the sed targets,
  and the cloud run counter only increases.

## Server-side workflow — verify in ASC

`docs/testflight.md` and `ios/setup-testflight.py` (re-runnable,
ASC-API based) describe a workflow that was set up through that
script. This audit did **not** re-query App Store Connect (no ASC
credentials were used), so the live settings must be verified in
ASC rather than trusted from the repo. As encoded in
`ios/setup-testflight.py` — **verify in ASC**:

- Workflow name `TestFlight`, enabled, `clean: false`,
  auto-cancel enabled.
- Start condition: branch `main`, starting only when any of these
  change: `ios/`, `Sources/SundialCore/`, `Package.swift`
  (`START_IF_ANY_FILE_MATCHES`).
- Container: `ios/SundialMobile.xcodeproj`.
- Single action: **Archive — iOS**, scheme `SundialMobile`,
  distribution `INTERNAL_ONLY` (TestFlight internal testing). No
  test action in the encoded workflow.
- Environment: Latest Release Xcode on Latest Release macOS.
- TestFlight: internal group `Phone` open to every build, holding
  every ASC team user (per `docs/testflight.md`).

## Cost inputs (not measured builds)

No build was run for this audit. Per triggered run: one
`brew install xcodegen` + `xcodegen generate`, one iOS Archive
(local Swift package `SundialCore` + the mobile app; no external
packages, no npm/pod step), and one internal TestFlight upload.
The path-filtered start condition is the main cost control: pushes
that touch none of `ios/`, `Sources/SundialCore/`, or
`Package.swift` should not start a run — verify that filter is
still the live one in ASC, since it is the difference between
"every Mac-app commit also archives iOS" and archive-on-iOS-change.
