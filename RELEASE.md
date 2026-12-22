# Release runbook

Blurt is built, signed, notarized, and published by GitHub Actions, not from a
maintainer's Mac. Every step is a workflow run or a click in the GitHub UI, so a
release can be driven from a browser, a phone, or a chat session with no terminal
anywhere in the loop. This file covers the security-critical custody and policy
decisions that aren't obvious from the scripts and the workflows.

## Request a release

With the GitHub CLI signed in and permission to run Actions, choose one command.

```sh
scripts/release.sh mac    # next Mac patch
scripts/release.sh ios    # next iOS TestFlight build
scripts/release.sh both   # request both independently
```

The script dispatches the bump workflows on `main` and returns without waiting.
Open each PR from its [workflow summary](https://github.com/AssemblyAI/blurt/actions).
Write the public release notes before merging each PR. Each platform keeps its
own version, PR and approval steps.

`both` attempts both requests even if the first fails. If either dispatch
fails, the script exits with an error. Check Actions before retrying just
the missing platform. A successful dispatch confirms the request only.

## iOS TestFlight

The iPhone and iPad app and its keyboard ship together. Their build number
advances independently of Mac releases. To request the next build, run

```sh
gh workflow run testflight-bump.yml --ref main
```

1. **Open the bump PR** from the workflow summary. The job commits both
   `CFBundleVersion` values in `App/BlurtiOS/project.yml` on
   `testflight/build-N` and keeps the marketing version. It uses the next
   number on `main`. If a manual upload already used that number, pass
   `-f build=N` with a higher integer. To change marketing version, edit
   both `CFBundleShortVersionString` values on the bump branch before merge.
2. **Write the public notes** in `release-notes/ios/N.md`, where N is the
   build number. Replace the TODO with up to six short bullets for testers.
   The comment lists changes since the previous iOS prerelease, or the last
   build edit for the first prerelease. The bullets go to GitHub and the
   English (US) **What to Test** field. The comment stays in the repo.
   Use `scripts/check-release-notes.sh` to check them before committing.
3. **Review the diff and merge after CI passes.** Like the Mac bump, the job
   leaves PR creation to a maintainer so the PR gets a `check` run. For
   example, for build 9 use `gh pr create --base main --head testflight/build-9 --fill`
   (fetch the branch first). A maintainer must merge the PR.
4. **Approve the upload** for that commit in the `testflight` environment.
   The compile job archives the merge SHA without Apple credentials.
   A fresh runner checks the restored app and keyboard, signs for App Store
   Connect, checks the exported IPA and waits for Apple processing. All
   internal groups with automatic distribution receive it.
5. **Review the external deployment** in the same environment. Approve it
   when prompted to distribute the build through the
   [Blurt public invite](https://testflight.apple.com/join/rbC3JhtD).
   The job verifies the group, sets What to Test, enables automatic
   notifications and submits to TestFlight App Review when needed.
   This also authorizes the public GitHub announcement. An agent must never
   approve either deployment. Neither job publishes to the App Store.

Once Apple accepts the submission or the build is already in review or testing,
the `prerelease` job publishes the invite above the notes at the same commit
under a tag such as `ios-v0.1.1-build.9`. No IPA is attached. The invite may
offer the previous build until Apple approves the new one. GitHub marks it as a
prerelease with `--latest=false` so the Mac updater keeps its DMG and appcast.
The GitHub Slack integration announces the prerelease in `#boardroom-blurt`.
The workflow sends no separate Slack message.

If a tester still sees the previous build, check the `external` job log for
the submission status and App Store Connect → TestFlight for the current
status. **Waiting for Review** means the public group has to wait for Apple.
An internal tester listed as **Invited** needs to accept the invitation
email on their device to access builds through the internal group.

Without dispatch access, request an explicit build by creating a marker
at a commit on `main`, for example
`git push origin main:refs/heads/testflight/build-9`. The job checks ancestry
and replaces only the marker SHA. Later pushes to that branch do nothing.
Only a build increase landing on `main` starts an upload, including a
hand-written bump with matching notes. An ordinary project edit skips it.

### TestFlight setup

- Use GitHub’s [`xcode-27` runner](https://github.blog/changelog/2026-10-15-xcode-27-runner-image-generally-available/)
  for the upload and the `ios-build` PR check. To prevent ITMS-90725,
  `scripts/testflight.sh` requires the iOS 27 SDK or later before archiving
  and checks `DTSDKName` in the app and keyboard in both the archive and
  exported IPA. It verifies the archive points to the inspected app and
  checks both executables, the complete set of app and extension bundles,
  and the shared App Group. The ad hoc signatures may grant only that group.
  On build bumps and changes to the archive scripts or workflow,
  `ios-build` also verifies a device archive without Apple credentials.
  The minimum supported OS remains iOS 18.
- Configure a GitHub environment named `testflight` with a required
  maintainer reviewer and a deployment branch policy allowing only the
  branch `main`. Keep Apple secrets in that environment only.
- Use AssemblyAI's team `B2VQF7Q2QY`, the existing App Store Connect record
  `com.assemblyai.blurt.iphone`, its `.keyboard` extension and the App Group
  `group.com.assemblyai.blurt.iphone` on both identifiers. Enable
  [automatic distribution](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers/)
  for the internal TestFlight groups that should receive each build.
- Keep the [external group's public link](https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers/)
  enabled and complete the beta description, feedback address and review
  information in App Store Connect. If the public link changes, update
  `invite` in `scripts/testflight.sh`, its test and this guide together.
  Anyone with the link can request access subject to the group's limits.
- Use a dedicated [team API key](https://developer.apple.com/documentation/appstoreconnectapi/creating-api-keys-for-app-store-connect-api)
  with access to provisioning, cloud distribution signing, uploads and
  external TestFlight distribution (App Manager or Admin).
  Team keys can access other apps on the team. Keep the downloaded private
  key outside the checkout. Set the two identifiers at the prompts and pipe
  the encoded key directly into GitHub from a Mac.

```sh
gh secret set ASC_KEY_ID --env testflight
gh secret set ASC_ISSUER_ID --env testflight
base64 -i /secure/path/AuthKey_KEYID.p8 | gh secret set ASC_KEY_P8_BASE64 --env testflight
```

For a local rehearsal, `scripts/testflight.sh archive "$(mktemp -d)"` builds
and checks the Release archive with ad hoc signatures and no Apple account.
Only the upload and external distribution steps receive the key. Xcode exports
with automatic signing and build renumbering disabled. Each step removes its
temporary key on exit.

If external distribution fails, check the build and review status in App
Store Connect. Fix missing metadata or wait for any earlier review of the
same version to finish, then re-run failed jobs. The `external` job looks up
the exact version and build and skips completed steps. It never re-uploads.

If the **distribution script needed a fix**, GitHub's **Re-run jobs** button
runs the old code. After the fix merges, resume on `main` with the original
TestFlight run ID from its Actions URL. This command resumes build 9.

```sh
gh workflow run testflight.yml --ref main -f upload_run=50396005388
```

This checks that the original push to `main` successfully uploaded the current
version and build, that its notes are unchanged and that the tag is still
available. A maintainer approves external distribution in `testflight`.
The workflow skips archiving and uploading and tags the original upload commit
after distribution succeeds.

If only GitHub publication fails, re-run just the failed `prerelease` job.
It accepts an existing published prerelease at the same commit and refuses
to move another tag.

If that job gets HTTP 403 creating the release after workflow files changed,
check whether a branch or tag still points at the original upload commit.
[GitHub can require extra permissions](https://github.blog/changelog/2023-11-02-github-actions-enforcing-workflow-scope-when-creating-a-release/)
when no such ref exists. After confirming external distribution succeeded
and no tag or draft exists, a maintainer can temporarily pin that commit.
Set `sha` to the full SHA from the original successful upload and `run` to
the run ID with the failed publication.

```sh
job="$(gh run view "${run:?}" --json jobs --jq '.jobs[] | select(.name == "prerelease" and .conclusion == "failure") | .databaseId')"
ref="refs/heads/testflight/recovery-${job:?}"
git push --force-with-lease="$ref:" origin "${sha:?}:$ref"
gh run rerun "$run" --job "$job"
```

Once the published prerelease tag points at the upload SHA, remove the
temporary branch with `git push --force-with-lease="$ref:$sha" origin ":$ref"`.
Both leases protect against overwriting someone else's work.

For an upload failure, check App Store Connect first.
If Apple hasn't accepted the upload, fix the setup and re-run the failed job
at the original SHA.
If Apple has the build, check its processing status and use a higher build
for any replacement. A processing timeout alone doesn't mean the upload failed.

## Build inputs shared by both releases

Both workflows compile on a fresh runner with read access and no signing
environment. CI downloads the XcodeGen archive pinned in
`scripts/ci-xcodegen.sh` and verifies its SHA-256 before extracting it.
For an upgrade, review the upstream release and change the version and
digest together. The PR checks exercise project generation on both platforms.

The compiler packs only the inputs listed in `scripts/release-handoff.sh`.
The signing job downloads the artifact by its ID from the same run. It
checks the SHA-256 from the compiler's job output before extracting into a
new temporary directory. These checks bind the transfer to that build.
Review the source, workflow and pins at the requested commit before approval.

**Treat intermediate artifacts as public.** The unsigned Mac inputs and the
ad hoc iOS archive have one day of retention. Keep credentials and local
configuration out of both builds. If the input expires before signing,
check for an existing upload, tag or draft before restarting the workflow.
PR checks keep their builds on the runner and test cross-job downloads with
a sample file.

## Shape of a release

The Mac build in `check.yml` and the signed build in `release.yml` use
`scripts/ci-mac-xcode.sh` to select Xcode 27.3 and verify the macOS 27.3 SDK
on GitHub’s `xcode-27` runner. The app still runs on macOS 15 and later.
The UI and static checks also cover macOS 26.

| Stage                                                 | Where                                                             | Gate                                                                                                  |
| ----------------------------------------------------- | ----------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------- |
| Bump `CFBundleShortVersionString` + `CFBundleVersion` | `release-bump` workflow on `macos-26` (`scripts/release-bump.sh`) | Lands on `main` via PR: normal review + the `check` workflow — merging it starts the release          |
| Compile the app without signing                       | `compile` job (`scripts/release-compile.sh`)                      | Package pins before and after compilation                                                             |
| Sign → notarize → staple → DMG → appcast              | `release` workflow, `build` job (`scripts/release-build.sh`)      | **`release-build` environment approval**, then signer-pin, Gatekeeper, mount-and-verify, EdDSA verify |
| Launch from the signed DMG                            | `smoke` job (`scripts/release-smoke.sh`)                          | Separate runner without credentials or write access                                                   |
| Tag, push, publish the GitHub Release + appcast       | `release` workflow, `publish` job (`scripts/release-publish.sh`)  | **`release-publish` environment approval** — the ship gate                                            |

The Mac packager uses `diskutil image` on macOS 26 or later to build a
compressed UDZO image. It copies the stapled app, a link to Applications and
[`tools/dmg/FinderLayout`](tools/dmg/FinderLayout) onto a writable APFS volume.
That file is the Finder window layout from the root of the 0.1.84 disk image
(`.DS_Store`). The 540 × 380 window has 96-point icons at (140, 180) for Blurt
and (400, 180) for Applications. To update the layout, arrange those items on a
clean writable image and copy its root `.DS_Store` after Finder saves it.
The Mac release rehearsal mounts the resulting image read-only and compares
the executable, layout and link with the inputs.

Start to finish:

1. **Start `release-bump`**, either by pushing a marker branch `release/vX.Y.Z`
   at `main` or by dispatching the workflow. It bumps `project.yml`, regenerates
   the project, and leaves the bump commit on `release/vX.Y.Z`. It deliberately
   does **not** open the PR — events created by `GITHUB_TOKEN` don't trigger
   workflows, so a PR opened from inside Actions would never get a `check` run
   and could never merge. The job summary links a one-click compare page.
2. **Open that PR and merge it.** Opened from outside Actions — by a person or
   by an agent with its own credentials — `check` runs normally. **Merging it
   starts `release`**; there is nothing to dispatch.
3. **Approve `release-build`** on the run page. Only then does the build job get
   the signing secrets.
4. **Install the DMG from the run's artifacts, then approve `release-publish`.**
   That is the ship gate: the tag, the GitHub Release and the appcast all come
   after it.

Step 1 needs no Actions permission, which is what lets an agent start the whole
thing. The rest is the maintainer's: **an agent never merges or queues a release
PR, and never approves its deployments** (see [The ship gate](#the-ship-gate)).

### Starting a bump without a dispatch

Dispatching a workflow needs the Actions UI or an API token with `actions:
write`. Pushing a branch doesn't, and a chat or web session generally has the
latter and not the former. So `release-bump` also triggers on a push of
`release/v[0-9]*`:

```sh
git push origin main:refs/heads/release/v0.1.37   # names the version; carries nothing
```

The branch name **is** the request — it names the version, and there is no
`default_target` guessing on this path. The workflow then checks out `main`,
verifies the marker is an **ancestor of `main`** (so it carries no commits of
its own), bumps on top of `main`'s tip, and force-pushes the result onto the
same branch, with the lease pinned to the exact sha it vetted.

That ancestor check is the security-relevant one. Without it, pushing a branch
would be a way to get a bot-authored commit sitting on top of arbitrary content,
and the PR that followed would quietly be about more than a version bump. With
it, the marker is a signal and the only commit that ends up on the branch is the
bump.

This path leans on the `GITHUB_TOKEN` rule in the opposite direction from
everywhere else here: the bump commit the job force-pushes does **not** re-fire
the push trigger that started it, which is what keeps it from looping. Don't
move this job to a PAT or an app token without adding a loop guard.

Only the push that **creates** the branch starts a bump. Later pushes to it —
the release notes, any fix-up — skip the job instead of failing the ancestor
check, so the release PR has no red `bump` run on it. To re-request a bump,
delete the branch and push the marker again; force-pushing a marker over an
existing branch is skipped too.

### What starts a release

A release is a deliberate act against one reviewed commit — never a side effect
of an arbitrary push, and never a tag trigger. Two things qualify:

- **The version-bump PR merging into `main`.** The push carries a changed
  `CFBundleShortVersionString`, which is what `release.yml`'s path filter and its
  `resolve` job look for. That merge is the deliberate act: the commit is
  reviewed, it passed `check`, and it is one specific sha.
- **A manual dispatch** to retry a failed build before the tag or draft exists, or
  to rehearse an update.

`resolve` checks pushes on Linux. Only a version change without an
existing tag starts a build. A manual dispatch that requests the full
`scripts/check.sh` suite runs this job on a separate Mac. The merged bump
has already passed `check` and skips that second run.

The signing runner verifies the commit, channel, version, build, bundle ID,
Sparkle configuration, signer and entitlements before importing credentials.
Review entitlement changes in `scripts/verify-release-inputs.sh` alongside
`project.yml`. The smoke, publish and staging jobs all download the same
signed artifact by ID. Only the smoke job launches the app.

One `GITHUB_TOKEN` caveat, the mirror of the one that keeps `release-bump` from
opening the PR: a merge performed **by** Actions with `GITHUB_TOKEN` doesn't
raise a `push` event, so it wouldn't start `release` either. A person clicking
Merge, GitHub's auto-merge, or an agent using its own credentials all work.

Leave the version input empty and `release-bump` takes the next patch itself,
using the same `default_target` / `decide_run` rules the release scripts have
always used (`scripts/release-lib.sh`, unit-tested by `release.test.sh`). It
refuses rather than guesses when the state is ambiguous: if `main` already
carries an unreleased bump it tells you to dispatch `release` instead, and if the
next patch number is already taken by a tag it stops and asks for an explicit
version rather than silently renumbering your release.

### Dry-running the signing path

Keep both production environments restricted to `main`, including during a
rehearsal. A branch can change the workflow itself. Skipping the publish job
doesn't protect the signing key from a workflow on that branch.

Use [staging](#rehearsing-an-update) for reviewed commits on `main`. To test
unmerged changes, use isolated test credentials and a separate feed. The
production workflow does not provision that test infrastructure.

### The ship gate

**The `release-publish` environment's required reviewer is the ship gate**:
install the DMG from the build's artifacts, then approve the `publish` job. The
`release-build` environment's reviewer comes before it, so the signing secrets
reach a runner only once a maintainer has said so.

The merge can't be the gate. `main` requires no approving review, and any of the
repository's write users can queue a PR or dispatch a workflow — so with no
environment gate, one write account (or an agent session holding one) could bump
the version, add code, and ship a signed, notarized build that Sparkle offers
every installed copy within a day. #653 dropped the publish gate as redundant
with the merge; it was restored for that reason.

Check the signer pin, Gatekeeper assessment, mounted image, EdDSA verification
and launch smoke test before approving publication. Leave `skip_smoke` off for
production. Rehearse updater changes on the
[staging feed](#rehearsing-an-update).

**An agent never merges, queues or enables auto-merge on a release PR, and never
approves its deployments**, even with the permission to: a release it started
and approved has no gate. Hand both to a person.

## Required repository configuration

Two environments (Settings → Environments). They scope the secrets and carry
the approvals, so neither is optional.

**`release-build`** — holds the signing and notary secrets. Set its deployment
branches to `main` only and give it a required reviewer. Without the branch
policy any write user could push a branch whose workflow names this environment
and prints the Developer ID and Sparkle keys. Without the reviewer, any merged
bump gets them.

| Secret                   | What                                                                                                    |
| ------------------------ | ------------------------------------------------------------------------------------------------------- |
| `SIGNING_P12_BASE64`     | Developer ID Application cert **and** private key, exported as `.p12`, base64-encoded                   |
| `SIGNING_P12_PASSWORD`   | The export password for that `.p12`                                                                     |
| `NOTARY_KEY_P8_BASE64`   | App Store Connect API key (`.p8`), base64-encoded — the preferred notary credential                     |
| `NOTARY_KEY_ID`          | That key's Key ID                                                                                       |
| `NOTARY_ISSUER_ID`       | That key's Issuer ID                                                                                    |
| `NOTARY_APPLE_ID`        | _Fallback only_ — Apple ID for notarization, if no API key is available                                 |
| `NOTARY_PASSWORD`        | _Fallback only_ — app-specific password for that Apple ID                                               |
| `SPARKLE_ED_PRIVATE_KEY` | Sparkle's EdDSA private key, as `generate_keys -x` exports it — see [Sparkle updates](#sparkle-updates) |

Prefer the API key. It is revocable on its own (an app-specific password is tied
to the Apple ID that owns it), it needs no keychain, and it never appears in a
process list — `notarytool --password` does.

**`release-publish`** — no secrets; it carries the ship gate. Deployment
branches `main`, and a required reviewer (see [The ship gate](#the-ship-gate)).

Producing the two base64 values:

```sh
# Signing identity: export from Keychain Access (or `security export`) as .p12,
# then encode. Keep the .p12 itself offline; never commit it, never sync it.
base64 -i Blurt-DeveloperID.p12 | pbcopy      # -> SIGNING_P12_BASE64

# Notary API key: download the .p8 once from App Store Connect (Users and
# Access -> Integrations -> Keys). Apple will not let you download it twice.
base64 -i AuthKey_XXXXXXXXXX.p8 | pbcopy      # -> NOTARY_KEY_P8_BASE64
```

## Signing key custody

The Developer ID Application key (`602F699488189767137DF15633B967B1371ACD86`,
team `B2VQF7Q2QY`) is the root of trust: Gatekeeper accepts anything signed with
it, so every published DMG must carry this signature. Protect it accordingly:

- The canonical copy is the `SIGNING_P12_BASE64` secret on the `release-build`
  environment. Keep the encrypted `.p12` backup **offline** — not on disk on a
  work machine, not in cloud sync.
- `release-build.sh` imports it into an **ephemeral keychain** created in a temp
  directory for that run and deleted on exit (success, failure, or `die` alike),
  with a random per-run password that never leaves the process. The key is never
  written to a persistent keychain on the runner, and the runner itself is
  destroyed after the job.
- The build then **pins the signer**: `verify_signer` re-derives the leaf
  certificate's SHA-256 fingerprint and the Team ID from the produced artifacts
  and refuses to continue unless both match the constants in
  `release-build.sh`. A build signed with any other (even otherwise-valid)
  Developer ID fails closed rather than shipping.
- **Local signing still works** for debugging a single stage on a Mac. With no
  `BLURT_SIGNING_P12_BASE64` in the environment, `release-build.sh` falls back to
  a dedicated keychain that stays **locked at rest**
  (`~/Library/Keychains/blurt-signing.keychain-db`), with a tight partition-list
  ACL (only `codesign` / `productsign` may use it) and a 15-minute auto-lock. It
  unlocks that keychain for the duration of the build and re-locks it on exit.
  The unlock password is resolved from, in order:
  `BLURT_SIGNING_KEYCHAIN_PASSWORD`, then `BLURT_SIGNING_KEYCHAIN_OP` (an
  `op://…` 1Password reference the script runs `op read` on — Touch ID fires),
  then an interactive prompt. It does **not** read the password from the login
  keychain, so the unlock secret never sits in login.

  ```sh
  export OP_ACCOUNT=assemblyai.1password.com
  export BLURT_SIGNING_KEYCHAIN_OP='op://Employee/Blurt signing keychain/password'
  scripts/release-build.sh --skip-checks
  ```

  Override the keychain path with `BLURT_SIGNING_KEYCHAIN` if it lives elsewhere.
  On that path the notary credential comes from the `blurt-notary` keychain
  profile, pinned to the signing keychain so a duplicate profile elsewhere on the
  search list can't shadow it.

- **Everyday dev builds never touch this key.** The `Debug` / `Debug-Local`
  configs sign with the **Apple Development** cert (login keychain, same team
  `B2VQF7Q2QY`), so `scripts/dev-build.sh` and Xcode builds work with the release
  keychain locked. Only `release-build.sh` uses the Developer ID key.

## Rotating the signing certificate

If the key is compromised (or the cert expires):

1. Revoke the Developer ID Application certificate in the Apple Developer portal.
2. Issue a new Developer ID Application certificate **on the same team**
   (`B2VQF7Q2QY`).
3. Update `IDENTITY` (the SHA-1 identity hash, from
   `security find-identity -v -p codesigning`) **and** `IDENTITY_SHA256` (the
   leaf cert's SHA-256 fingerprint, from
   `openssl x509 -noout -fingerprint -sha256 -in <cert.pem>`) in
   `scripts/release-build.sh`. Both are pinned; a stale `IDENTITY_SHA256` fails
   the build at `verify_signer` rather than shipping the wrong signer.
4. Re-export the new cert + key as a `.p12` and replace `SIGNING_P12_BASE64` and
   `SIGNING_P12_PASSWORD` on the `release-build` environment.
5. Cut a fresh notarized release.

Rotating to a new cert **within the same team** (`B2VQF7Q2QY`) is invisible to
users: Gatekeeper accepts any valid Developer ID, and Sparkle (see
[Sparkle updates](#sparkle-updates)) installs an update whose EdDSA signature
verifies against the key the running copy carries. Rotate the certificate and
the EdDSA key in **separate** releases, never together — Sparkle tolerates a
change to one of the two, not both. A **team change** (new Team ID) is worth
avoiding on principle; rehearse it on the staging feed before shipping it.

## Rotating the notary credential

**API key (CI):** revoke the key in App Store Connect (Users and Access →
Integrations → Keys), generate a new one, download the `.p8` once, and replace
`NOTARY_KEY_P8_BASE64` / `NOTARY_KEY_ID` / `NOTARY_ISSUER_ID`.

**App-specific password (the CI fallback, and the local keychain profile):**
revoke the old password at appleid.apple.com and mint a new one. For CI, replace
`NOTARY_PASSWORD`. For a local `blurt-notary` profile, re-run
`xcrun notarytool store-credentials blurt-notary --keychain
~/Library/Keychains/blurt-signing.keychain-db --apple-id <you> --team-id
B2VQF7Q2QY --password <new-app-specific-password>`. The profile is submit-only;
it cannot sign.

## Sparkle updates

Installed copies update themselves with [Sparkle](https://sparkle-project.org).
Each release carries an `appcast.xml` asset; every installed copy polls
`https://github.com/AssemblyAI/blurt/releases/latest/download/appcast.xml`
(`SUFeedURL`, from the `BLURT_SPARKLE_FEED_URL` build setting in `project.yml`),
so the feed moves to a release at the moment
`release-publish.sh` flips it live and repoints `/latest` — never before its
assets are verified. The appcast's one item names the versioned
`Blurt-X.Y.Z.dmg` on that release, with the DMG's EdDSA signature and length.

`release-build.sh` produces the feed after notarizing and stapling the DMG.
The verified copy of Sparkle's `sign_update` from the SwiftPM artifact signs it, and
`scripts/verify-sparkle-signature.swift` checks that signature against the
`SUPublicEDKey` read out of the **built app** — the key every installed copy
will check — before the appcast is written. A private key that doesn't match
fails the build, not users' updates. The build reads `SUFeedURL` back out of
the built app the same way, and refuses to start while `SPARKLE_PUBLIC_ED_KEY`
is still the placeholder.

The release script checks the exact path and SHA-256 of Sparkle’s
`bin/sign_update` before use. On a Sparkle upgrade, verify the vendor archive
against the checksum in the locked revision’s `Package.swift`, review that
specific executable and update the version and digest in `verify_sparkle_signer`
in `scripts/release-lib.sh`. The archive also contains a legacy signer.

Sparkle compares `CFBundleVersion` (`sparkle:version`), not the marketing
version, so the build number must rise with every release — `release-bump.sh`
already increments it on each bump.

### Release notes

The update window shows the appcast item's `<description>`, which
`release-build.sh` writes as Markdown (Sparkle renders it natively) from
**`release-notes/X.Y.Z.md`** — written by a person, every release:

- **The bump PR scaffolds it.** `release-bump.sh` commits the file with the
  commits since the previous release in an HTML comment (context for the writer
  and the reviewer; comments never ship) and a `TODO` where the notes go.
  `check` fails while the `TODO` is there, so the bump PR can't merge until the
  notes are written — and approving that PR is the editorial review.
- **A release build refuses to run without it.** There is no automatic
  fallback for a release; commit subjects are written for reviewers, not users.
  For an untagged version that didn't come through `release-bump.sh`,
  `scripts/check-release-notes.sh --new X.Y.Z` writes the same scaffold.
  (A `--staging` rehearsal alone falls back to filtered commit subjects, since
  only the tester sees them.)
- **`scripts/check-release-notes.sh` lints it** (via `check.sh`, and again in the
  build), using `lint_release_notes` in `release-lib.sh`:
  - bullets only, at most **6**, each at most **100** characters;
  - each starts with a capital letter — lead with the verb ("Add…", "Fix…",
    "Paste now works in…") — and none with "We";
  - no filler phrases — _seamless_, _under the hood_, _various improvements_
    and the rest of `RELEASE_NOTES_BANNED` in `release-lib.sh`, the one list
    to extend when a new tic shows up;
  - no emoji;
  - no developer leakage: PR numbers, `chore:`/`fix:` prefixes, backticks,
    filenames, `snake_case` or `camelCase` identifiers (real product names like
    macOS or YouTube are allow-listed in `RELEASE_NOTES_PROPER_NOUNS`).
- **The GitHub release shows them too.** `release-publish.sh` puts the same
  notes at the top of the release page, with GitHub's generated "What's Changed"
  PR list and the checksums below them.

The staging fallback measures from tags, so the build job checks out with full
history; on a shallow checkout that path fails fast.

#### Writing them

The lint only catches the obvious. These are the rules it can't check, and
they apply equally to a person or an agent drafting the notes.

**The reader** uses Blurt to dictate and has never seen this repo. They're
reading a small window between them and the app they just tried to open, so
they want one glance: what's different for me, and should I install it now?

**Translate each commit into what the user notices.** Describe what they can
now do, or what stopped going wrong, never what the code does.

| Commit subject                                            | Note                                               |
| --------------------------------------------------------- | -------------------------------------------------- |
| Paste into rebranded Electron apps like Codex             | Paste into Codex and other Electron apps           |
| Add Intel (x86_64) Mac support — build universal binaries | Run Blurt on Intel Macs                            |
| Drop the same-window separator after the user types       | Fix a stray space before dictated text             |
| Switch auto-updating to Sparkle                           | Get new versions automatically: Blurt checks daily |

**Leave out** anything a user wouldn't notice: refactors, CI, tests, docs and
README changes, dependency bumps, work reverted in the same release, and fixes
for bugs that never shipped. Six bullets is a ceiling, not a target — a
release with one real change gets one bullet.

**Order** by how much a user notices it: new things they can do, then fixes to
things they hit, then everything else.

**Word it** plainly and specifically:

- Name the actual thing: the app (Google Docs, Codex), the key (fn), the
  setting, as it's spelled in the app ("Enhanced transcripts").
- Start with the verb in the imperative — "Add", "Fix", "Paste", "Run" — or
  with the thing now working ("Paste now works in…").
- One fact per bullet. No "and more", no "various", no adjectives doing the
  work of a fact ("faster" only with what got faster).
- No sales voice: nothing a user would read as marketing, and no apology or
  internal backstory for a fix.
- A fix says what was wrong in the user's words ("Fix a stray space before
  dictated text in Google Docs"), not the mechanism.

**The model** — v0.1.57's notes, from the first rehearsal:

```md
- Get new versions automatically: Blurt checks daily and installs updates when you say so
- Use the fn key to start dictating
- Add text shortcuts: say a phrase and Blurt pastes the saved text in its place
- Paste into Codex and other Electron apps
- Run Blurt on Intel Macs
- Report a bug from the main window
```

Then read them where users will — the rehearsal below shows the real window.

### Rehearsing an update

A shipped build whose updater is broken can't be fixed by an update, so every
user it reaches has to download again by hand. Before the first Sparkle release
— and before any change to the updater, the feed, the signing, or the appcast —
prove that an installed build updates itself, using the real pipeline:
Developer ID, notarization, the CI secret, and GitHub's download redirects.

The one difference is the feed. `release-build.sh --staging` builds an app that
polls the **`sparkle-staging`** prerelease instead of `/latest`, with an appcast
whose DMG lives there too. That prerelease is never marked latest, so
`/releases/latest/download/` — every shipped copy's feed — can't resolve to it,
and `release-publish.sh` refuses to publish a staging build.

The stage script verifies the local checksums and commit before updating the
existing mutable prerelease. It checks the release ID again before replacing
the feed. If the staging target is missing or immutable, stop and use an
isolated test feed. Keep release immutability and the production branch policy
in place.

1. Choose two reviewed builds on `main` with increasing `CFBundleVersion`
   values. For **rc1**, dispatch **release** on `main` with **staging** checked
   and the current version. The build uses the normal signing approval. The
   stage job updates the existing staging prerelease.
2. Install rc1 from the run's artifacts in a disposable account or VM. The
   staging app shares the shipping bundle ID. Use synthetic data, grant its
   permissions and dictate once.
3. Once the higher build is on `main`, dispatch **release** with **staging**
   checked again for **rc2**. Check the version and notes. If the bump also
   started a production run, the workflows share a concurrency group. A
   pending production approval blocks staging until that run finishes or is
   cancelled.
4. In rc1, choose **Check for Updates…**.

Check, in order:

- The update window names rc2 and shows the changelog — and the notes read
  well there: short enough to take in at a glance, nothing a user would have to
  look up. Adjust `release-notes/X.Y.Z.md` until they do.
- It downloads, installs, and relaunches as rc2 (Settings → Updates shows the
  version).
- **Accessibility survives**: dictate into another app right after the
  relaunch. If the paste fails, the update broke the grant — don't ship.
- **Install on quit**: stage an rc3, turn on "Download and install updates
  automatically", quit, relaunch, and confirm it is rc3.
- An update found mid-dictation doesn't interrupt the recording.
- Launched from `~/Downloads` instead of `/Applications` (App Translocation),
  Sparkle either updates or says why — it doesn't fail silently.
- From a standard (non-admin) account, it asks for an administrator password
  rather than failing.

Discard the test session afterward. A staged app keeps polling
`sparkle-staging` and will only ever see staged builds.

For fast iteration on the update window's look alone, a local loop is quicker:
two locally signed builds with the shipping bundle id, a hand-written appcast,
and `python3 -m http.server`. It skips everything the rehearsal exists to
prove, so it is no substitute.

### One-time setup: the key pair

The EdDSA key pair is the updater's root of trust, separate from the Developer
ID key: an installed copy accepts an archive signed by the private half of the
public key it shipped with. It also accepts one whose app matches its Developer
ID signature ([Key custody and rotation](#key-custody-and-rotation)). On the maintainer's Mac, with Sparkle's tools
(in the Sparkle release tarball, or `…/SourcePackages/artifacts/sparkle/Sparkle/bin/`
after any build):

```sh
./bin/generate_keys                  # creates the pair in the login keychain; prints the public key
./bin/generate_keys -x sparkle.key   # exports the private key for the CI secret
```

1. Put the printed public key in `App/Blurt/project.yml` as
   `SPARKLE_PUBLIC_ED_KEY`, replacing the placeholder, and land it through the
   normal PR flow.
2. Paste the contents of `sparkle.key` into the `SPARKLE_ED_PRIVATE_KEY` secret
   on the `release-build` environment, then delete the file.
3. Back up the private key outside the keychain and never commit it. The
   current backup is a 1Password document, "Blurt Sparkle EdDSA private key",
   in the maintainer's private vault — not a shared one, since anyone holding
   the key can sign an update installed copies accept, without the Developer ID
   key. An offline copy beside the Developer ID `.p12`
   is a sensible second.

### Key custody and rotation

**Either key alone is enough to sign an update.** Sparkle accepts an app update
when its EdDSA signature verifies against the running copy's public key, **or**
when its Developer ID signature matches the running app's
(`validateUpdateForHost` in Sparkle 2.10.1's `SUUpdateValidator.m`). That is
what makes rotating one key at a time possible, and it means the two keys are
not two layers of protection.

**Losing the EdDSA private key** leaves the Developer ID signature as the only
way to update installed copies: ship an update signed with the same Developer ID
that carries a new `SPARKLE_PUBLIC_ED_KEY` and is signed with the new private
key. Rehearse it on the staging feed first. Losing both keys strands every
installed copy. Keep the offline backup.

Treat a **leak of either key** as a full compromise of the updater. An attacker
with one key still has to get the update to users, for example by changing the
appcast on a GitHub release, but does not need the other key. For a leaked
Developer ID key, follow
[Rotating the signing certificate](#rotating-the-signing-certificate). For a
leaked EdDSA key, rotate it; copies that haven't installed the bridge release
still trust the old one. To rotate: generate a new pair, ship one bridge release that is signed with the
**old** private key but carries the **new** `SPARKLE_PUBLIC_ED_KEY` (run that one
build with `BLURT_SPARKLE_VERIFY_PUBLIC_KEY` set to the old public key, since the
build otherwise verifies against the key the app carries), then switch the
secret to the new private key for every release after it.

## A bad release: roll forward, never roll back

Preserve every tag, draft and public release. GitHub’s
[immutable release policy](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases)
prevents reuse of a deleted immutable release’s tag. A correction needs a higher
marketing version and build number. Start a new bump and follow both approvals.

- **Build failed before publication.** Confirm there is no tag, draft or live
  release for this version. Retry the failed build at the reviewed commit.
- **A tag or draft exists.** Stop and inspect the original run. Retain the
  artifacts, checksums, source commit, tag and draft ID. Check any mismatch
  before proceeding. The publisher cannot safely resume a partial upload.
- **Publication timed out.** Check the release, its tag and the public downloads
  against the original build. If already live and correct, leave it in place.
  A timeout can occur after GitHub has accepted the request.
- **A lookup failed.** Resolve the access or connectivity problem and inspect
  GitHub again before deciding whether a new release is needed.

The publisher checks both version numbers against the highest published Mac
version and its tagged project. It creates a draft, verifies both DMG names,
`Blurt.app.dSYM.zip` and `appcast.xml` by digest and download, then rechecks the
tag, draft ID and file list before making that draft latest. For a local run,
install `jq` and use a GitHub account that can see drafts.
