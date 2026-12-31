# Veil for iOS

<p align="center">
  <img src=".github/assets/banner.png" width="100%" alt="Veil for iOS">
</p>

iPhone and iPad client of [Veil](https://github.com/The-Veil-Foundation/veil-macos).
It shares its model and core layer with the macOS app through the `macos`
submodule, so parsers, config builder, subscriptions, routing and
localization behave identically.

```bash
git clone --recurse-submodules https://github.com/The-Veil-Foundation/veil-ios.git
```

The iOS app is a real VPN, not a proxy: it uses Apple's **NetworkExtension**
(`NEPacketTunnelProvider`) so every app on the device is tunnelled — Telegram,
Safari, games, UDP, background traffic.

It ships **one** unified Rust core: **[veil-core](https://github.com/The-Veil-Foundation/veil-core)**
(based on [yzewe/ryNet](https://github.com/yzewe/ryNet)), linked statically via `VeilCore.xcframework`.

## How the packet path works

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

## Layout

| Path | What it is |
|---|---|
| `Veil.xcodeproj` | App, PacketTunnel extension, and Widget targets |
| `App/` | SwiftUI app (server list, settings, routing, DNS, stats, QR) |
| `Tunnel/` | `PacketTunnelProvider` — the whole VPN |
| `Shared/` | App-group paths, app↔extension IPC, config writer |
| `Widgets/` | iOS Home Screen / Lock Screen widgets |
| `Frameworks/` | `VeilCore.xcframework` (fetched or built from `veil-core`) |
| `Config/` | Entitlements + target `Info.plist` files |
| `Scripts/` | Core fetch/build scripts and app build/version scripts |
| `macos/` | Submodule: [veil-macos](https://github.com/The-Veil-Foundation/veil-macos). Shared models, parsers, routing, and localization |

## Protocols

Powered natively by **`veil-core`**:

- **VLESS** (REALITY, TLS, XTLS Vision, post-quantum encryption, XHTTP, gRPC, WebSocket, HTTPUpgrade)
- **VMess AEAD**, **Trojan**, **Shadowsocks** (AEAD & 2022)
- **Hysteria2**, **TUIC v5**, **AnyTLS**
- **WireGuard**, **Yggdrasil**, **SOCKS**, **HTTP/HTTPS**

## Building

```bash
# 1. Fetch prebuilt VeilCore.xcframework (or build locally from ../veil-core)
Scripts/fetch-veil-core.sh
# or explicitly build from ../veil-core:
Scripts/build-veil-core.sh

# 2. Open Veil.xcodeproj in Xcode, or build from CLI
```

If `macos/` is empty, run `git submodule update --init` first.

## Signing and capabilities

Running the tunnel on a real device needs a paid Apple Developer account —
the `packet-tunnel-provider` Network Extension entitlement is only issued
through a paid Apple Developer Program membership ($99/year).

The App ID for **both** the app and the extension must have:

- **Network Extensions** → `packet-tunnel-provider`
- **App Groups** → `group.dev.local.veil`

The simulator builds without a team, but NetworkExtension does not run there —
use it for UI work only.

## Why there is no iOS build to download yet

The tunnel needs the `packet-tunnel-provider` Network Extension entitlement. Apple only issues
that entitlement through a **paid Apple Developer Program membership** ($99/year) — a free
personal team cannot provision it.

If you'd like to help fund Apple Developer membership and notarization:

- **TON** — `UQDsbwQEaspICRDSW4oSNmL0PXxDlnfkiMuqoUbK7ufiCVXj`
- **RUB** — [CloudTips](https://pay.cloudtips.ru/p/a207bf02)

Nothing in the app is paywalled — Veil remains free and open source either way.

## License

Copyright (C) 2026 The Veil Foundation.

Veil for iOS is free software, licensed under the **GNU General Public License v3.0 or later (`GPL-3.0-or-later`)** — see [LICENSE](LICENSE), matching [veil-macos](https://github.com/The-Veil-Foundation/veil-macos).
The linked [veil-core](https://github.com/The-Veil-Foundation/veil-core) library (based on [yzewe/ryNet](https://github.com/yzewe/ryNet)) is licensed under **GPL-3.0-or-later**.
See [THIRD_PARTY_LICENSES.txt](THIRD_PARTY_LICENSES.txt) for third-party notices and [TRADEMARKS.md](TRADEMARKS.md) for brand guidelines.
