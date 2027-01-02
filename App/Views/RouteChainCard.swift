import SwiftUI

/// Compact multi-hop route card shown below `StatusCard` whenever a chain entry
/// server is configured or the active/selected target is a Yggdrasil node.
/// Mirrors `veil-macos`'s `RouteChainCard` in native iOS styling.
struct RouteChainCard: View {
    @Environment(ServerStore.self) private var store
    @Environment(TunnelController.self) private var tunnel
    @Environment(Loc.self) private var loc

    @State private var showPicker = false

    private var targetServer: ProxyConfig? {
        if tunnel.isConnected, let id = tunnel.activeServerID {
            return store.server(withID: id) ?? store.server(withID: store.selectedServerID)
        }
        return store.server(withID: store.selectedServerID)
    }

    private var entryServer: ProxyConfig? {
        store.chainEntryServer
    }

    private var isYggTarget: Bool {
        targetServer?.isYggdrasilAddress == true
    }

    var shouldShow: Bool {
        entryServer != nil || isYggTarget
    }

    private var yggConfigured: Bool {
        store.settings.yggdrasil.isConfigured
    }

    private var isSameAsExit: Bool {
        guard let entry = entryServer, let target = targetServer else { return false }
        return entry.id == target.id
    }

    var body: some View {
        if shouldShow {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(loc("Route chain"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        showPicker = true
                    } label: {
                        Text(loc("Change"))
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.borderless)

                    if entryServer != nil {
                        Button {
                            withAnimation {
                                store.setChainEntry(nil)
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(loc("Remove from chain"))
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if let entry = entryServer, !isSameAsExit {
                            hopPill(title: serverTitle(entry),
                                    badge: loc("Entry"),
                                    icon: "arrow.right.circle.fill",
                                    tint: .blue)
                            chevron
                        }

                        if isYggTarget {
                            hopPill(title: "Yggdrasil",
                                    badge: yggConfigured ? loc("Mesh") : loc("Not configured"),
                                    icon: "network",
                                    tint: yggConfigured ? .purple : .orange)
                            chevron
                        }

                        if let target = targetServer {
                            hopPill(title: serverTitle(target),
                                    badge: loc("Exit"),
                                    icon: "globe",
                                    tint: .green)
                        }
                    }
                }

                if isSameAsExit {
                    Label(loc("Entry and exit are the same server — chain is bypassed."),
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            .padding(.vertical, 4)
            .sheet(isPresented: $showPicker) {
                ChainEntryPickerSheet()
            }
        }
    }

    private func serverTitle(_ server: ProxyConfig) -> String {
        let custom = store.annotation(for: server.id).nameOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (custom?.isEmpty == false) ? custom! : server.name
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.tertiary)
    }

    private func hopPill(title: String, badge: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption2)
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 0) {
                Text(badge)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Text(title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tint.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(tint.opacity(0.25), lineWidth: 0.5)
        )
    }
}

/// Sheet for picking or clearing the first-hop (chain entry) server.
private struct ChainEntryPickerSheet: View {
    @Environment(ServerStore.self) private var store
    @Environment(Loc.self) private var loc
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""

    private var candidates: [ProxyConfig] {
        let runnable = store.allServers.filter {
            VeilCoreProfileBuilder.supports($0) && !$0.isYggdrasilAddress
        }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return runnable }
        return runnable.filter {
            serverTitle($0).localizedCaseInsensitiveContains(q)
                || $0.address.localizedCaseInsensitiveContains(q)
        }
    }

    private func serverTitle(_ server: ProxyConfig) -> String {
        let custom = store.annotation(for: server.id).nameOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (custom?.isEmpty == false) ? custom! : server.name
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        store.setChainEntry(nil)
                        dismiss()
                    } label: {
                        HStack {
                            Label(loc("Direct (no chain entry)"), systemImage: "arrow.forward")
                            Spacer()
                            if store.settings.chainEntryServerID == nil {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                }

                Section(loc("Entry server")) {
                    ForEach(candidates) { server in
                        Button {
                            store.setChainEntry(server.id)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(serverTitle(server))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(verbatim: "\(server.proto.rawValue.uppercased()) · \(server.address)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if store.settings.chainEntryServerID == server.id {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: loc("Search servers…"))
            .navigationTitle(loc("Chain entry"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(loc("Done")) { dismiss() }
                }
            }
        }
    }
}
