# ZLoadIPA

![ZLoadIPA logo](logo.png)

Open-source sideload helper for iPhone, by GhostMox + Dotzy. MIT licensed.

**Anisette default: jkcoxson** — `https://mac-ani.jkcoxson.com`
(also built in: jkcoxson Windows ADI `https://ani.jkcoxson.com`, SideStore, SideStore (New), plus a custom URL field).

## What v0.1.0 does

- Import `.ipa` files into an on-device library (Files app visible too)
- Shows size, date added and SHA-256 so you can verify what you imported
- Pick / customise / test your anisette server (`/v3/client_info` check)
- Share an IPA to SideStore, AltStore or LiveContainer to sign + install

## Honest limits — read this

**This build does NOT sign or install IPAs yet, and it never asks for your
Apple ID password.** No fake signing, no fake install button.

Real on-device signing needs, in order:

1. Apple developer-services auth — anisette headers + GrandSlam sign-in
2. Certificate + provisioning-profile flow for your team
3. Re-signing the IPA with that identity (AltSign-style)
4. An install route to the device itself (pairing file / LocalDevVPN-style tunnel)

That is the roadmap. Until it lands, ZLoadIPA is the library + anisette
front-end, and SideStore/AltStore/LiveContainer do the actual signing.

Free Apple ID limits (7-day expiry, app-ID caps) are Apple's and stay,
whatever signer you use. Only use an anisette server you trust — it takes
part in Apple sign-in.

## Build (unsigned IPA, no Mac needed)

GitHub Actions builds an unsigned IPA on every push
(`.github/workflows/build-ipa.yml` → `ci/build.sh`, XcodeGen + xcodebuild,
`CODE_SIGNING_ALLOWED=NO`). Download the `ZLoadIPA-unsigned-ipa-*` artifact
and sideload it with SideStore/AltStore/LiveContainer.

Locally with a Mac: `brew install xcodegen && xcodegen generate`, then open
`ZLoadIPA.xcodeproj`.

## Roadmap

- [ ] v0.1 library + anisette config/test (this)
- [ ] Apple ID sign-in via anisette + GrandSlam (password never stored)
- [ ] Certificate / provisioning management
- [ ] IPA re-signing
- [ ] On-device install via pairing + tunnel
- [ ] Refresh before 7-day expiry
