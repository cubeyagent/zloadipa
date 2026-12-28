# ZLoadIPA

![ZLoadIPA logo](logo.png)

Open-source IPA signer for iPhone, by GhostMox + Dotzy.

**Anisette default: jkcoxson** — `https://mac-ani.jkcoxson.com`
(also built in: jkcoxson Windows ADI `https://ani.jkcoxson.com`, SideStore,
SideStore (New), plus a custom URL field).

## What v0.2.0 does — real signing

- Import `.ipa` files into an on-device library (Files app visible too),
  with size, date added and SHA-256
- **Sign in with your Apple ID via GrandSlam** (SRP-6a, with 2FA), using
  anisette data from your chosen server — jkcoxson by default.
  Your password is used for that sign-in and **never stored**
- Creates/reuses a signing certificate on your team, registers this
  iPhone's UDID, creates App IDs (app + extensions) and downloads
  provisioning profiles from Apple
- **Really resigns the IPA** and saves `<name>-signed.ipa` in
  Documents/Signed, ready to share
- Handles Apple's 2025-12-25 GrandSlam change: ZLoadIPA names itself
  (`X-Apple-Client-App-Name: ZLoadIPA`, `capp`/`cbid` in the request)
  instead of pretending to be Xcode, and retries with a fresh anisette
  identity when Apple refuses a new one with `-29004`

GrandSlam auth, the developer-portal calls and the resigning are done by
[SideSign](https://github.com/SideStore/SideSign) (SideStore project,
pinned in `project.yml`) and its open-source dependencies — see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). ZLoadIPA's own code is
the UI, the anisette choice, the GrandSlam identity headers and the
Keychain storage (anisette identity + signing certificate only).

## Honest limits — read this

**Signing is real. Installing on this same iPhone is not built yet.**
Putting a signed IPA onto the phone from inside the phone needs a pairing
file + tunnel (LocalDevVPN/minimuxer style). Until that lands, ZLoadIPA
hands you the signed IPA to install from a computer or another tool.
There is no fake install button.

Other real limits:

- Free Apple ID: 7-day expiry, App ID caps, certificate caps. If your team
  already has the maximum certificates, ZLoadIPA asks before revoking one —
  revoking breaks apps signed with it (for example SideStore) until they
  are re-signed. Nothing is revoked without your tap.
- iOS does not let apps read their own UDID, so you paste it once (from
  SideStore/AltStore, a pairing file, or a computer).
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
- [ ] On-device install via pairing + tunnel
- [ ] Refresh before 7-day expiry

## License

AGPL-3.0 (see [LICENSE](LICENSE)). ZLoadIPA links SideSign (GPL-3.0) and
AnisetteKit/CodeSignKit (AGPL-3.0), so the combined app is distributed
under the AGPL-3.0 with full source — this repo.
