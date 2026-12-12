# Checkmate releases

`Version.env` owns the native version and monotonically increasing build number.
Version 0.9.3 is build 32.
Version 0.9.3 targets macOS 14+ with universal Apple Silicon and Intel binaries.
Build tooling runs on the build host with Xcode 27; this is separate from the runtime target.
Development and release builds use
separate application identifiers and data directories.

Build and artifact verification run on the build host. The coordinating Mac signs the copied
artifacts and submits them through its `chase-notary` keychain profile. The login keychain does not always keep
that profile; `bash scripts/notary-profile.sh` makes it again from the Apple ID, app-specific password and team in
the untracked `.env`, prints names but never values, and checks it with Apple before a release needs it.
Neither signing nor notarization executes application code; credentials are never copied. Following XiaolaiDict's release process, the app is signed with
hardened runtime and a secure timestamp, notarized and stapled before the DMG is
created. The DMG is signed, notarized and stapled separately. Verification mounts
the final image read-only and checks the shipped app's signature, ticket, resources
and Gatekeeper assessment. Hardened-runtime signing includes the audio-input
entitlement required by the voice coach, without debugger access. Building and signing launch no app and play
no audio; only final verification runs the shipped app, once (see below).

Synchronize the source to the test host and run `bash scripts/acceptance.sh` there. It records the
source hashes before building and writes `acceptance.json` only when every gate passes on an unchanged tree.
On the test host, where Codex is signed in, also run `bash scripts/live-voice.sh /absolute/path/to/live-voice.json`.
It drives the production voice coach against the live provider with no microphone or speaker: scripted narration
at two efforts, a typed coach turn in English, Chinese and Spanish whose narration must be verified, a network game's
hint, a mini-game review reading, a training game's coach turn, and a Settings voice preview. It costs a little provider usage, so it is never a gate. The report records the tree's source hashes,
and `prepare-release.sh` checks a report it is given against the tree.
Both are optional. When `CHECKMATE_ACCEPTANCE_EVIDENCE` or `CHECKMATE_LIVE_VOICE_REPORT` is not set, `release.sh` and
`prepare-release.sh` print a warning naming what was not checked (never silent), `CHECKMATE_SKIP_VERIFICATION_REASON`
adds why when set, and `prepare-release.sh` still refuses a build that mutates tracked sources. The release notes
must then say which checks did not run.
When the build host is a different Mac from the test host, copy the evidence directory and the report to it.
Then run from this checkout, naming that evidence directory and report on the build host:

```sh
CHECKMATE_RELEASE_HOST=your-build-host CHECKMATE_RELEASE_ROOT=/absolute/path/to/checkmate \
  CHECKMATE_ACCEPTANCE_EVIDENCE=/absolute/path/to/evidence \
  CHECKMATE_LIVE_VOICE_REPORT=/absolute/path/to/live-voice.json bash scripts/release.sh
```

Run it from a clean checkout of tag `v<version>`: it refuses uncommitted changes, any
other commit, and an accepted tree whose source hashes differ from the tag's, and it
records the commit in the app's Info.plist (`CheckmateSourceCommit`). After it finishes,
`bash scripts/publish-release.sh` creates the GitHub release with the DMG, the tag's source
archive and `SHA256SUMS`, then dispatches `update-homebrew.yml`, which rewrites the
`xiaolai/tap` cask (it refuses to re-publish or downgrade and needs the `HOMEBREW_TAP_TOKEN`
secret).
After publishing, run release hygiene: only the most recent release is kept. `bash scripts/release-hygiene.sh` lists
every older GitHub release (with its assets), every older `v*` tag on origin and here, the older
`build/release/Checkmate-<version>*` files and, on each host named in `CHECKMATE_HYGIENE_HOSTS`, the older
`~/Developer/checkmate-release-<version>*` directories; `--apply` removes them. It refuses unless the current version
is GitHub's latest release, so it never leaves none. GitHub deletions are permanent.
Packaging refuses a tree whose source hashes differ from the accepted run. Final verification also runs the
mounted, notarized app once with `--package-check` (engine move, rules and lessons; no window, state or audio).

Before the remote build, `release.sh` checks the notary keychain profile (`notarytool history`) and that
the signing identity (`CHECKMATE_SIGN_ID`, default the Developer ID) is in this Mac's keychain, so neither
fails only after the build host has built the app.
`scripts/check-package.py` checks every package's version, build number, microphone usage string,
license files and the deployment target of each architecture slice; non-release builds must use their own
`com.lixiaolai.checkmate.*` identifier. `--release-identity` (the unsigned release build) also requires
`com.lixiaolai.checkmate` and the `CheckmateSourceCommit` stamp; `--release` (the mounted DMG) adds a
Developer ID signature, hardened runtime and secure timestamp on the app, CheckmateMCP and the engine.
Both hosts receive `build/release/Checkmate-<version>.dmg`; only the final
stapled DMG is distributable. Keep its SHA256 and matching source archive together.
The Stockfish source archive, build recipe, network and licenses are in this
repository. Signing changes Stockfish's bytes: the packaged build manifest retains
the original hash as `unsignedBinarySHA256` and records the signed hash, which
`check-package.py` compares with the shipped binary during packaging and final verification.
The app does not check the engine binary's hash at runtime: before first use it validates only the
network file, against a SHA-256 compiled into the app, and it uses the binary's hash only to identify
cached review analysis. The checkout's engine remains unmodified.

Release notes must distinguish automated verification from human acceptance.
Standard game review and its voice coach are available. Review grades moves by default from 0.9.0, although no person
has yet reviewed the grades; the beginner opponent remains opt-in until novice play has been completed. From 0.9.0 voice
connects only after the learner agrees once; once connected, the review voice coach is on by default, as from 0.7.7. How
it sounds in review has not yet been checked by a person listening.
Do not mark those criteria passed merely because the release has been packaged.

Git publication requires a configured remote. Never push unrelated tags or skip
hooks. Run Jev's `secret-scan` before commit/publication and `commit-message` on the
proposed message. Exclude raw agent sessions, build evidence, Python caches and
uncompressed recording masters from source history.

Compatibility acceptance distinguishes compilation and Rosetta execution on the test host
from physical Intel and macOS 14 runtime tests. Do not claim older-system runtime
acceptance solely from a lower deployment target or successful cross-compilation.
