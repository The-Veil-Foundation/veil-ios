import SwiftUI

/// Native Yggdrasil mesh overlay (`200::/7`) settings for `veil-core`.
struct YggdrasilView: View {
    @Environment(ServerStore.self) private var store
    @Environment(Loc.self) private var loc

    var body: some View {
        @Bindable var store = store
        let ygg = $store.settings.yggdrasil

        Form {
            Section {
                Toggle(loc("Enable Yggdrasil overlay"), isOn: ygg.enabled)
                Toggle(loc("Dial peers through server chain"), isOn: ygg.useChainEntry)
                Stepper(value: ygg.mtu, in: 1280...65535, step: 20) {
                    LabeledContent("MTU", value: "\(store.settings.yggdrasil.mtu)")
                }
            } footer: {
                Text(loc("Routes 200::/7 Yggdrasil endpoints natively inside Veil Core."))
            }

            Section(loc("Peers")) {
                TokenListEditor(values: ygg.peers, placeholder: "tls://host:port, quic://host:port")
                if !store.settings.yggdrasil.invalidPeers.isEmpty {
                    Text(loc("Invalid peer URI format."))
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Section(loc("Identity (optional)")) {
                TextField(loc("Private key (hex or base64)"), text: ygg.privateKey)
                    .font(.callout.monospaced())
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                SecureField(loc("Default link password"), text: ygg.password)
            }
        }
        .navigationTitle("Yggdrasil")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { store.save() }
    }
}
