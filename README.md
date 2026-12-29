# ZLoadIPA

![ZLoadIPA logo](logo.png)

Open-source IPA signer and installer for iPhone, by GhostMox + Cubey.

**Anisette default: jkcoxson** — `https://mac-ani.jkcoxson.com`
(also built in: jkcoxson Windows ADI `https://ani.jkcoxson.com`, SideStore,
SideStore (New), plus a custom URL field).

## What v0.3.0 does — real signing, install and refresh

- Import `.ipa` files into an on-device library (Files app visible too),
  with size, date added and SHA-256
- **Sign in with your Apple ID via GrandSlam** (SRP-6a, with 2FA), using
  anisette data from your chosen server — jkcoxson by default.
  Your password is used for that sign-in and **never stored**
- Creates/reuses a signing certificate on your team, registers this
  iPhone, creates App IDs (app + extensions) and downloads
  provisioning profiles from Apple
- **Really resigns the IPA** and saves `<name>-signed.ipa` in
  Documents/Signed, ready to share
- **Really installs on this iPhone**: import its pairing file once, keep
  LocalDevVPN on, and ZLoadIPA stages the signed IPA over AFC and
  installs it through installation_proxy (minimuxer, the SideStore
  library) — or sign and install in one tap
- **Refresh button**: apps ZLoadIPA installed are listed with their
  expiry; Refresh (or Refresh all) re-signs the original IPA and
  installs it over the old copy, restarting the 7-day clock
- **Recording-safe**: there is no UDID field and the UDID is never
  shown. It is read silently from the pairing file / tunnel and kept in
  the Keychain with the pairing file; the Apple ID email masks itself
  while the screen is being recorded, and status errors are scrubbed of
  identifiers
- Handles Apple's 2025-12-25 GrandSlam change: ZLoadIPA names itself
  (`X-Apple-Client-App-Name: ZLoadIPA`, `capp`/`cbid` in the request)
  instead of pretending to be Xcode, and retries with a fresh anisette
  identity when Apple refuses a new one with `-29004`

GrandSlam auth, the developer-portal calls and the resigning are done by
[SideSign](https://github.com/SideStore/SideSign); on-device install is
done by [minimuxer](https://github.com/SideStore/minimuxer) (pairing
file + loopback tunnel + em_proxy + AFC + installation_proxy). Both are
SideStore-project libraries pinned in `project.yml` — see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). ZLoadIPA's own code is
the UI, the anisette choice, the GrandSlam identity headers, the
install/refresh flow and the Keychain storage (anisette identity,
signing certificate, pairing file and device identifier — none of them
ever displayed).

## Honest limits — read this

**Signing, installing and refreshing are real — with the tunnel on.**
On-device install needs two one-time things: this iPhone's pairing file
(import it in the Sign tab; export one with iloader, SideStore or a
computer) and the LocalDevVPN tunnel connected while you install or
refresh. Without them ZLoadIPA says exactly that and can still sign and
share the signed IPA. There is no fake install button, and a failed
install shows the device's real error.

Refresh is a button, not magic: it needs you signed in (your password is
never stored) and the tunnel on, so there is no silent background
refresh yet. Refresh before the 7-day expiry or the app stops opening
until you refresh it.

Other real limits:

- Free Apple ID: 7-day expiry, App ID caps, certificate caps. If your team
  already has the maximum certificates, ZLoadIPA asks before revoking one —
  revoking breaks apps signed with it (for example SideStore) until they
  are re-signed. Nothing is revoked without your tap.
- iOS does not let apps read their own UDID, so ZLoadIPA reads it
  silently from the pairing file or live through the tunnel. You never
  type it and it is never shown — safe to screen-record. A Remote
  Pairing file carries no UDID, so with one of those the tunnel must be
  up before the first sign.
- Only use an anisette server you trust — it takes part in Apple sign-in.
- Apple can change GrandSlam again; if sign-in breaks, it breaks for every
  sideload tool, not just this one.

## Build (unsigned IPA, no Mac needed)

GitHub Actions builds an unsigned IPA on every push
(`.github/workflows/build-ipa.yml` → `ci/build.sh`, XcodeGen + xcodebuild,
`CODE_SIGNING_ALLOWED=NO`, Swift packages resolved from GitHub). Download
the `ZLoadIPA-unsigned-ipa-*` artifact and sideload it with
SideStore/AltStore/LiveContainer.

Locally with a Mac: `brew install xcodegen && xcodegen generate`, then open
`ZLoadIPA.xcodeproj`.

## Roadmap

- [x] v0.1 library + anisette config/test
- [x] Apple ID sign-in via anisette + GrandSlam (password never stored)
- [x] Certificate / App ID / provisioning management
- [x] IPA re-signing
- [x] On-device install via pairing file + tunnel (minimuxer)
- [x] Refresh button before 7-day expiry (manual, tunnel on)
- [ ] Background refresh reminders

## License

AGPL-3.0 (see [LICENSE](LICENSE)). ZLoadIPA links SideSign (GPL-3.0) and
AnisetteKit/CodeSignKit (AGPL-3.0), so the combined app is distributed
under the AGPL-3.0 with full source — this repo.
