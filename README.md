# alt-tab-macos-free

[lwouis/alt-tab-macos](https://github.com/lwouis/alt-tab-macos) with the Pro gating removed,
rebuilt from upstream automatically. GPL-3.0, in both directions.

## Install

Requires macOS 12 or newer on Apple Silicon. Releases contain only arm64 binaries.

```bash
curl -fsSL https://raw.githubusercontent.com/ihciah/alt-tab-macos-free/main/scripts/install.sh | bash
```

It downloads the [latest release](https://github.com/ihciah/alt-tab-macos-free/releases/latest),
verifies the signature, backs up whatever AltTab you already have into
`~/Library/Application Support/AltTab-backups/`, installs, and launches.

No `sudo`, and it doesn't want your password: `/Applications` is writable by admin users and
`tccutil` acts on your own TCC database. If a `curl | bash` one-liner ever asks for a password,
that's your cue to [read this installer before running it](scripts/install.sh).

Then grant **Accessibility** in System Settings → Privacy & Security. AltTab cannot switch
windows without it, so this step isn't optional; the installer opens the right pane for you. Add
**Screen Recording** too if you want window thumbnails rather than icons.

<details>
<summary>Manual install, if you'd rather not pipe a script into bash</summary>

```bash
# download and unzip AltTab-<version>-unlocked.zip from the releases page, then:
osascript -e 'quit app "AltTab"'
ditto /Applications/AltTab.app ~/Desktop/AltTab-backup.app   # if you have one already
rm -rf /Applications/AltTab.app
ditto ~/Downloads/AltTab.app /Applications/AltTab.app
open /Applications/AltTab.app
```

Releases are Developer ID-signed and notarized by Apple, so Gatekeeper can verify them normally;
removing the quarantine attribute is neither necessary nor recommended.

macOS binds a permission grant to the bundle ID *and* the code signature. Upgrading from an older
self-signed release changes that identity once, so if the new app cannot see windows, clear its
old grants and enable them again:

```bash
tccutil reset Accessibility com.lwouis.alt-tab-macos
tccutil reset ScreenCapture com.lwouis.alt-tab-macos
```

For clarity — a grant from upstream's Developer ID also has a different identity. The installer
handles these one-time permission resets automatically.

</details>

Your existing AltTab preferences carry over untouched — same bundle ID, same defaults domain.

## Why this exists

AltTab shipped free under the GPL for years. In v11.0.0 (2026-05-21) it became freemium: a
14-day trial, after which some features you already had stop working.

The interesting part isn't the price, it's the machinery. From `src/pro/scheduling/` upstream:

```
Day1WelcomeLetterWindow   Day4TourPopover        Day12HeadsUpPopover
Day15ProactiveWindow      Day15HardGatePopover   Day15FullUpgradeWindow
Day21ReminderPopover      Day35FinalWindow
```

Eight scheduled prompts across 35 days, plus a "free pass ladder" that lets a locked feature work
once so the upgrade window has a pretext to appear in context. Preferences you set during the
trial aren't merely ignored when it ends: they're snapshotted, silently downgraded, and held
until you pay (`ProFeature.degradable`).

There's also no way back. Upstream's repository currently carries **343 git tags but only 10
GitHub releases**, and all ten are v11.x — the Pro era. Every release predating the paywall has
been removed from the releases page, so the last fully free build, v10.12.0, is no longer
downloadable as a binary from the project that published it for years. The tags survive, so you
can still compile it, which is the only reason that isn't a GPL problem. Draw your own conclusion
about why; the effect is that "just stay on the old version" stopped being an option for anyone
who doesn't own Xcode.

Charging for software is fine. Building a five-week behavioural funnel into a keyboard shortcut
utility is a choice, and deleting the exits is another, and the GPL exists precisely so those
choices don't have to be yours too.

Section 0 of the GPL-3.0 calls this a "covered work" and gives you the right to run, modify, and
redistribute a modified version. Upstream ships the entire licensing system as source in
`src/pro/`. This repository is that source with the gates set to open, published right back under
the same licence.

If you use AltTab daily, [pay upstream](https://alt-tab.app) — the app is genuinely good and
years of maintenance went into it. This fork is for people who'd rather not be nagged eight times
into it.

## What the patch changes

[`scripts/unlock_pro.py`](scripts/unlock_pro.py) rewrites `LicenseManager` so the app is
permanently in the `.pro` state:

- `isProAvailable` always true, `isProLocked` always false — App Icons and Titles styles,
  auto-size, search in the switcher, and the extra shortcuts all work
- `computeState()` returns `.pro`, so no trial clock ever starts and `ProTransitionScheduler`
  arms none of the eight prompts above
- the licence API is never contacted, on any code path

It also repoints Sparkle at [this repo's appcast](appcast.xml) and swaps `SUPublicEDKey` in
`Info.plist` for our own EdDSA public key. Left alone, the app would fetch upstream's feed and
replace itself with the official locked build; with the key swapped it will refuse to install
anything not signed by this repo's release key.

Untouched: AppCenter crash reporting is compiled in but never starts, because the app secret is
only injected by upstream's release CI. Nothing is sent anywhere.

## Updating

In-app updates work: AltTab checks this repo's appcast on its usual schedule, and "Check for
updates…" in the menubar does what you'd expect. Re-running the install command is equally fine.

Permissions survive updates signed by the same Developer ID team:

```bash
codesign -dvv /Applications/AltTab.app
# Authority=Developer ID Application: <name from the signing secret>
# TeamIdentifier=<release-team-id>

spctl --assess --type execute --verbose=4 /Applications/AltTab.app
# accepted
# source=Notarized Developer ID
```

macOS remembers a permission grant against the bundle's designated requirement. Ad-hoc signing
produces `cdhash H"..."`, which changes on every build; a Developer ID signature instead binds
the requirement to the team identifier and certificate chain. The first upgrade from this repo's
old self-signed identity therefore needs one permission reset, while subsequent Developer ID
updates retain their grants.

The build verifies the signed, notarized, and stapled app before recreating the final ZIP for
publication. The installer checks both the expected team ID and Gatekeeper's assessment before
replacing an installed app.

## How it stays current

| branch | contents |
|---|---|
| `main` | upstream's `master`, mirrored daily, plus the tooling commit. What you're looking at now |
| `tooling` | the durable source for that tooling: patch script, build script, installer, workflows |
| `unlocked` | generated: pristine upstream release tag + patch, force-pushed on every sync |

[`sync.yml`](.github/workflows/sync.yml) runs daily at 06:30 UTC. It rebuilds `main` from
upstream's master so this fork reads *1 commit ahead, 0 behind* rather than drifting, then
compares upstream's latest release to ours on a cheap Linux runner and stops there when nothing
is new — only a genuine new version reaches the macOS build job.

GitHub can cancel an unassigned hosted macOS job after 15 minutes. An Ubuntu controller retries
that specific runner-acquisition failure up to 12 times, allowing three hours for capacity to
become available. Only this acquisition condition is retried; compilation, signing, notarization,
and publishing failures still stop immediately. Every attempt uses the same immutable source
commit and a unique dispatch token, preventing stale or unrelated runs from being claimed.
The inner arm64 worker has its own 180-minute execution timeout and receives the signing
credentials; the controller only dispatches and watches. A newer controller explicitly
supersedes older pending or live releases instead of silently losing its place in the queue.

Nothing is ever merged or rebased. Every branch is regenerated from pristine upstream and
force-pushed, so upstream changes cannot produce a conflict, by construction. The price is that
`main` is disposable: edit `tooling`, never `main`, or your change is gone by morning.

The patch anchors on Swift declarations rather than line context. If upstream renames one of the
four required anchors, `unlock_pro.py` exits non-zero and the build goes red rather than quietly
shipping something still locked.

## Known caveats

- **One-time permission migration.** Upgrading from the older self-signed releases changes the
  designated requirement. The installer detects that change and resets Accessibility and Screen
  Recording so fresh grants can bind to the Developer ID signature.
- **You're still trusting a third-party build.** Apple notarization checks malware and signing
  requirements, not whether you endorse this fork's changes; inspect `unlocked` and the tooling
  before granting accessibility access if that distinction matters to you.
- **Same bundle ID as upstream**, so it replaces the official app rather than living beside it.
  Don't leave a second AltTab bundle in `/Applications` — macOS resolves bundle IDs to whichever
  copy it feels like.
- **Cosmetic leftovers.** The gradient "PRO" badges still appear next to features in Settings,
  and the Upgrade tab still exists, now cheerfully reporting "Pro activated". Only the gating is
  patched, not the marketing. The menubar's "Get Pro" item does disappear.
- **macOS 12 minimum**, raised from upstream's 10.13 because current Xcode refuses to build the
  older deployment target.
- **The daily sync can pause itself.** GitHub disables scheduled workflows after 60 days without
  repository activity, and bot pushes may not count. If releases go quiet while upstream ships,
  that's why — any commit to `main` wakes it up.
- **In-app updates trust one key.** The app installs only what verifies against the EdDSA public
  key baked into its `Info.plist`, whose private half lives in this repo's Actions secrets. That's
  the same trust model as upstream's Sparkle setup, aimed at a different key. If you'd rather not
  extend that trust, delete the `SUFeedURL` behaviour by patching `feedURLString` back to `nil`
  and update by hand.

- **`main` is force-pushed daily.** It's a mirror, not a working branch. Anything committed there
  directly is lost on the next sync; the tooling lives on `tooling`.

## Signing and notarization in CI

Every CI build requires a Developer ID Application identity and App Store Connect API key;
missing credentials or a rejected notarization stops artifact upload and publication.

| Actions secret | Contents |
|---|---|
| `SIGNING_P12_BASE64` | Base64-encoded P12 containing the Developer ID certificate and private key |
| `SIGNING_P12_PASSWORD` | Password for that P12 |
| `SIGNING_IDENTITY` | Full `Developer ID Application: …` certificate common name expected by CI |
| `SIGNING_TEAM_ID` | Authorized release team ID, checked independently from the certificate name |
| `APP_STORE_CONNECT_API_KEY_BASE64` | Base64-encoded App Store Connect `.p8` private key |
| `APP_STORE_CONNECT_KEY_ID` | The API key's ID |
| `APP_STORE_CONNECT_ISSUER_ID` | Issuer UUID for the team API key |

`SPARKLE_ED_PRIVATE_KEY` is a separate Ed25519 key required to sign the appcast for every release;
its public half is baked into the app by `unlock_pro.py`. The build validates it before starting a
release, submits the ZIP to Apple with `notarytool`, staples the returned ticket to `AltTab.app`,
recreates the ZIP, and only then uploads artifacts, publishes releases, or generates the appcast.

## Building it yourself

```bash
git clone --branch v11.4.3 https://github.com/lwouis/alt-tab-macos.git src
python3 scripts/unlock_pro.py src

export SIGN_IDENTITY='Developer ID Application: Your Name (TEAMID)'
export DEVELOPMENT_TEAM='TEAMID'
export EXPECTED_TEAM_ID="$DEVELOPMENT_TEAM"
export APP_STORE_CONNECT_API_KEY_PATH="$HOME/.appstoreconnect/private_keys/AuthKey_KEYID.p8"
export APP_STORE_CONNECT_KEY_ID='KEYID'
export APP_STORE_CONNECT_ISSUER_ID='ISSUER-UUID'
bash scripts/build.sh src 11.4.3
```

If the signing identity is not in the default keychain search list, also set `SIGN_KEYCHAIN`.
The final `dist/AltTab-11.4.3-unlocked.zip` is Developer ID-signed, notarized, and stapled. There
is no unsigned fallback.

The version argument is load-bearing: upstream's Info.plist takes `CURRENT_PROJECT_VERSION` from
their release CI, and without it `App.version`'s force-cast crashes the app on launch.
