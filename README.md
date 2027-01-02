<p align="center">
  <img src=".github/assets/logo.png" width="128" height="128" alt="Veil">
</p>

<h1 align="center">Veil for iOS</h1>

<p align="center">
  A fast, native VPN client for iPhone and iPad.<br>
  Free and open source.
</p>

<p align="center">
  <a href="https://veil.faustyu.xyz">Website</a> ·
  <a href="https://github.com/The-Veil-Foundation/veil-macos">macOS</a> ·
  <a href="https://github.com/The-Veil-Foundation/veil-android">Android</a> ·
  <a href="https://github.com/The-Veil-Foundation/veil-ios/issues">Issues</a> ·
  <a href="#support-the-ios-build">Support</a>
</p>

<p align="center">
  <a href="https://www.gnu.org/licenses/gpl-3.0"><img src="https://img.shields.io/badge/License-GPL_v3-blue.svg" alt="License: GPL v3"></a>
  <a href="https://github.com/The-Veil-Foundation/veil-ios/actions/workflows/ios.yml"><img src="https://img.shields.io/github/actions/workflow/status/The-Veil-Foundation/veil-ios/ios.yml?branch=main&label=build" alt="Build"></a>
  <img src="https://img.shields.io/badge/iOS-17%2B-black?logo=apple&logoColor=white" alt="iOS 17+">
  <img src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white" alt="Swift 6">
  <img src="https://img.shields.io/badge/core-veil--core-orange" alt="Core: veil-core">
  <img src="https://img.shields.io/badge/build-from_source-lightgrey" alt="Build from source">
</p>

---

Veil for iOS is the iPhone and iPad client of [Veil](https://github.com/The-Veil-Foundation/veil-macos).
It is a real VPN, not a proxy: Apple's **NetworkExtension** (`NEPacketTunnelProvider`) tunnels
every app on the device — Telegram, Safari, games, UDP, background traffic. It ships **one** unified
Rust core: **[veil-core](https://github.com/The-Veil-Foundation/veil-core)** (based on
[yzewe/ryNet](https://github.com/yzewe/ryNet)), linked statically via `VeilCore.xcframework`.

The model and core layer are shared with the macOS app through the `macos` submodule, so parsers,
config builder, subscriptions, routing and localization behave identically on both.

> **No downloadable build yet.** The tunnel needs an entitlement Apple only grants to paid
> developer accounts — see [Support the iOS build](#support-the-ios-build). Anyone with a paid
> account can [build it from source](#build-from-source).

> **Disclaimer.** Veil is a client for proxy protocols intended for privacy, development, and
> lawful circumvention of censorship. You are responsible for complying with the laws and terms
> of service that apply to you.

## Protocols

Powered natively by **`veil-core`**:

- **VLESS** (REALITY, TLS, XTLS Vision, post-quantum encryption, XHTTP, gRPC, WebSocket, HTTPUpgrade)
- **VMess AEAD**, **Trojan**, **Shadowsocks** (AEAD & 2022)
- **Hysteria2**, **TUIC v5**, **AnyTLS**
- **WireGuard**, **Yggdrasil**, **SOCKS**, **HTTP/HTTPS**

## How it works

```
apps ──► iOS routing table ──► utun (created by NetworkExtension)
                                 │  file descriptor
                                 ▼
                      veil-core userspace TUN stack
                                 │  routing rules, sniffing, DNS
                                 ▼
  VLESS / VMess / Trojan / SS / Hysteria2 / TUIC / AnyTLS / WireGuard / Yggdrasil
                                 │
                                 ▼
                              server
```

`NEPacketTunnelProvider` applies the network settings, resolves the `utun` file
descriptor, and hands it straight to `veil-core` (`VeilCoreBridge`), which runs
its userspace TCP/UDP/DNS stack in-process with the low-memory iOS profile.

## Build from source

```bash
git clone --recurse-submodules https://github.com/The-Veil-Foundation/veil-ios.git && cd veil-ios

# 1. Fetch prebuilt VeilCore.xcframework (or build locally from ../veil-core)
Scripts/fetch-veil-core.sh
# or explicitly build from ../veil-core:
Scripts/build-veil-core.sh

# 2. Open Veil.xcodeproj in Xcode, or build from CLI
```

> If `macos/` is empty, run `git submodule update --init` first.

The simulator builds without a team, but NetworkExtension does not run there — use it for UI work only.

<details>
<summary>Signing and capabilities</summary>

Running the tunnel on a real device needs a paid Apple Developer account — the
`packet-tunnel-provider` Network Extension entitlement is only issued through a paid Apple
Developer Program membership ($99/year).

The App ID for **both** the app and the extension must have:

- **Network Extensions** → `packet-tunnel-provider`
- **App Groups** → `group.dev.local.veil`

</details>

## Project layout

| Path | What it is |
| --- | --- |
| `Veil.xcodeproj` | App, PacketTunnel extension, and Widget targets |
| `App/` | SwiftUI app (server list, settings, routing, DNS, stats, QR) |
| `Tunnel/` | `PacketTunnelProvider` — the whole VPN |
| `Shared/` | App-group paths, app ↔ extension IPC, config writer |
| `Widgets/` | iOS Home Screen / Lock Screen widgets |
| `Frameworks/` | `VeilCore.xcframework` (fetched or built from `veil-core`) |
| `Config/` | Entitlements + target `Info.plist` files |
| `Scripts/` | Core fetch/build scripts and app build/version scripts |
| `macos/` | Submodule: [veil-macos](https://github.com/The-Veil-Foundation/veil-macos). Shared models, parsers, routing, and localization |

## Support the iOS build

The tunnel needs the `packet-tunnel-provider` Network Extension entitlement, which Apple only
issues through a **paid Apple Developer Program membership** ($99/year).

If you'd like to help fund Apple Developer membership and notarization:

- **TON** — `UQDsbwQEaspICRDSW4oSNmL0PXxDlnfkiMuqoUbK7ufiCVXj`
- **RUB** — [CloudTips](https://pay.cloudtips.ru/p/a207bf02)

Nothing in the app is paywalled — Veil remains free and open source either way.

## Other platforms

- **macOS** — [veil-macos](https://github.com/The-Veil-Foundation/veil-macos)
- **Android / Android TV** — [veil-android](https://github.com/The-Veil-Foundation/veil-android)

## Acknowledgements

- [The-Veil-Foundation/veil-core](https://github.com/The-Veil-Foundation/veil-core) (based on [yzewe/ryNet](https://github.com/yzewe/ryNet)) — unified Rust proxy and TUN engine

## Star History

<a href="https://star-history.com/#The-Veil-Foundation/veil-ios&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=The-Veil-Foundation/veil-ios&type=Date&theme=dark">
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=The-Veil-Foundation/veil-ios&type=Date">
    <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=The-Veil-Foundation/veil-ios&type=Date">
  </picture>
</a>

## License

Copyright (C) 2026 The Veil Foundation.

Veil for iOS is free software, licensed under the **GNU General Public License v3.0 or later (`GPL-3.0-or-later`)** — see [LICENSE](LICENSE), matching [veil-macos](https://github.com/The-Veil-Foundation/veil-macos).
The linked [veil-core](https://github.com/The-Veil-Foundation/veil-core) library (based on [yzewe/ryNet](https://github.com/yzewe/ryNet)) is licensed under **GPL-3.0-or-later**.
See [THIRD_PARTY_LICENSES.txt](THIRD_PARTY_LICENSES.txt) for third-party notices and [TRADEMARKS.md](TRADEMARKS.md) for brand guidelines.
