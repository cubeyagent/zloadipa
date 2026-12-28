# Third-party notices

ZLoadIPA's signing and on-device install are built on these open-source
libraries, fetched as Swift packages at build time (nothing is vendored
into this repo):

- **SideSign** — https://github.com/SideStore/SideSign
  GrandSlam SRP-6a authentication, Apple Developer Portal APIs,
  certificate/provisioning management, IPA resigning.
  Pinned revision: `752d1ef602aa792a432ffa1e71646dc1ecf7363c`
  License: GPL-3.0 (per upstream README).
- **CodeSignKit** — https://github.com/mahee96/CodeSignKit
  Mach-O / app-bundle code signing, CMS signatures, PKCS#12.
  License: AGPL-3.0.
- **GSACryptoKit** — https://github.com/mahee96/GSACryptoKit
  SRP-6a and GrandSlam cryptography.
  License: see upstream repo.
- **AnisetteKit** — https://github.com/mahee96/AnisetteKit
  Anisette data / ADI provisioning (remote-server mode is what ZLoadIPA
  uses, jkcoxson by default).
  License: AGPL-3.0. Copyright © Magesh K.
- **libdeflate** — https://github.com/SideStore/libdeflate
  Compression for IPA packaging. License: see upstream repo.
- **swift-crypto** — https://github.com/apple/swift-crypto
  License: Apache-2.0.
- **minimuxer** — https://github.com/SideStore/minimuxer
  On-device lockdown muxer: pairing file, loopback tunnel, AFC staging,
  installation_proxy install, provisioning-profile install.
  Pinned revision: `f7799c48a95a09ec4c94a8df58b0a55e0d8bb2bb`
  License: AGPL-3.0.
- **em_proxy** — https://github.com/SideStore/em_proxy
  WireGuard loopback server used by minimuxer (prebuilt xcframework
  fetched by minimuxer's package manifest).
  License: see upstream repo.
- **idevice / libimobiledevice gateways** — minimuxer's device-service
  backends (jkcoxson's idevice and libimobiledevice).
  License: see upstream repos.
- **ZIPFoundation** — https://github.com/weichsel/ZIPFoundation
  License: MIT.

Because AnisetteKit, CodeSignKit and minimuxer are AGPL-3.0, ZLoadIPA as a combined
work is distributed under the AGPL-3.0 with its full source in this repo.
Upstream copyright notices remain with their authors. ZLoadIPA is not
affiliated with Apple, SideStore or AltStore.
