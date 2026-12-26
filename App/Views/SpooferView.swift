import SwiftUI

/// Subscription Spoofer & HWID settings (parity with Veil Android SettingsPage.SPOOFER).
struct SpooferView: View {
    @Environment(ServerStore.self) private var store
    @Environment(Loc.self) private var loc

    @State private var hwid = DeviceID.hwid
    @State private var hwidDraft = ""
    @State private var copied = false
    @State private var showRegenerateConfirm = false

    var body: some View {
        @Bindable var store = store

        Form {
            Section {
                Picker(loc("User-Agent preset"), selection: $store.settings.spooferPreset) {
                    ForEach(SpooferPreset.allCases) { preset in
                        Text(loc(preset.title)).tag(preset)
                    }
                }
                .onChange(of: store.settings.spooferPreset) { _, preset in
                    switch preset {
                    case .happ:
                        store.settings.userAgentOverride = ""
                    case .veil:
                        store.settings.userAgentOverride = "Veil/\(AppVersion.current)"
                    case .custom:
                        break
                    }
                    store.save()
                }

                if store.settings.spooferPreset == .custom {
                    TextField(loc("Custom User-Agent"), text: $store.settings.userAgentOverride)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onSubmit { store.save() }
                }

                Text(verbatim: "\(loc("Sent as")): \(effectivePreview)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            } header: {
                Text(loc("User-Agent"))
            } footer: {
                Text(loc("Happ preset automatically probes panels with Happ/3.0.0 and falls back to Veil if needed."))
            }

            Section {
                Toggle(loc("Send HWID with subscription requests"), isOn: $store.settings.sendHwid)
                    .onChange(of: store.settings.sendHwid) { _, _ in store.save() }

                VStack(alignment: .leading, spacing: 2) {
                    Text(loc("Device ID"))
                    Text(verbatim: hwid)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                Button(copied ? loc("Copied") : loc("Copy"), systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = hwid
                    copied = true
                }
                Button(loc("Regenerate"), systemImage: "arrow.triangle.2.circlepath") {
                    showRegenerateConfirm = true
                }
                HStack {
                    TextField(loc("Set the ID by hand"), text: $hwidDraft)
                        .font(.callout.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onSubmit(applyManualHwid)
                    Button(loc("Apply"), action: applyManualHwid)
                        .disabled(DeviceID.normalizedManual(hwidDraft) == nil)
                }
            } header: {
                Text(loc("Device ID (HWID)"))
            }
        }
        .navigationTitle(loc("Spoofer"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { hwid = DeviceID.hwid }
        .onDisappear { store.save() }
        .confirmationDialog(loc("Regenerate"),
                            isPresented: $showRegenerateConfirm,
                            titleVisibility: .visible) {
            Button(loc("Regenerate"), role: .destructive) {
                hwid = DeviceID.regenerate()
                hwidDraft = ""
            }
            Button(loc("Cancel"), role: .cancel) {}
        } message: {
            Text(loc("A new ID looks like a new device to your provider and may use up a device slot."))
        }
    }

    private var effectivePreview: String {
        switch store.settings.spooferPreset {
        case .happ: return "Happ/3.0.0 → Veil/\(AppVersion.current)"
        case .veil: return "Veil/\(AppVersion.current)"
        case .custom: return DeviceInfo.userAgent(override: store.settings.userAgentOverride)
        }
    }

    private func applyManualHwid() {
        guard let applied = DeviceID.setManual(hwidDraft) else { return }
        hwid = applied
        hwidDraft = ""
    }
}
