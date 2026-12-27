import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// The single "add something" screen.
///
/// There is deliberately no subscription-vs-link choice: the user pastes,
/// scans or picks whatever they have and `AddInputClassifier` works out which
/// it is. The sheet just reports what it found and does the right thing.
struct AddView: View {
    @Environment(ServerStore.self) private var store
    @Environment(Loc.self) private var loc
    @Environment(\.dismiss) private var dismiss

    var initialText: String = ""

    @State private var text = ""
    @State private var nameText = ""
    @State private var sendID = true
    @State private var separateID = true
    @State private var pendingID = DeviceID.shortened(UUID().uuidString)
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showScanner = false
    @State private var showFileImporter = false
    @State private var photoItem: PhotosPickerItem?
    @State private var detent: PresentationDetent = .height(440)

    private var input: AddInput { AddInputClassifier.classify(text) }
    private var isSubscriptionInput: Bool {
        if case .subscription = input { return true }
        return false
    }

    var body: some View {
        // PhotosPicker's label builder is @Sendable, so the localized title has
        // to be resolved here rather than inside the closure.
        let fromImageTitle = loc("From image…")
        let isEmpty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Input card with monospaced placeholder + inline Paste / Clear button
                    VStack(alignment: .leading, spacing: 8) {
                        ZStack(alignment: .topLeading) {
                            TextEditor(text: $text)
                                .font(.system(.footnote, design: .monospaced))
                                .scrollContentBackground(.hidden)
                                .frame(minHeight: 112, maxHeight: 168)
                                .padding(.horizontal, 10)
                                .padding(.top, 8)
                                .padding(.bottom, 38)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)

                            if text.isEmpty {
                                Text("https://…/sub\nvless://…")
                                    .font(.system(.footnote, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                                    .padding(.horizontal, 15)
                                    .padding(.top, 16)
                                    .allowsHitTesting(false)
                            }
                        }
                        .overlay(alignment: .bottomTrailing) {
                            Group {
                                if isEmpty {
                                    // System PasteButton avoids the "Allow Paste?" alert
                                    PasteButton(payloadType: String.self) { strings in
                                        guard let pasted = strings.first else { return }
                                        append(pasted)
                                    }
                                    .labelStyle(.titleAndIcon)
                                    .buttonBorderShape(.capsule)
                                    .controlSize(.small)
                                } else {
                                    Button {
                                        text = ""
                                        nameText = ""
                                        sendID = store.settings.sendHwid
                                        separateID = true
                                        errorMessage = nil
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 19))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(loc("Clear"))
                                }
                            }
                            .padding(10)
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        )

                        detectionFooter
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                    }

                    if case .subscription(let url) = input {
                        let existing = store.subscriptions.first { $0.url == url }
                        let sendsID = existing?.sendsDeviceID(global: store.settings.sendHwid) ?? sendID
                        TextField(loc("Name (optional)"), text: $nameText)
                            .autocorrectionDisabled()
                            .disabled(isLoading)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color(.secondarySystemGroupedBackground))
                            )

                        if existing == nil {
                            VStack(spacing: 0) {
                                Toggle(loc("Send HWID with subscription requests"), isOn: $sendID)
                                    .font(.subheadline)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                if sendID {
                                    Divider()
                                        .padding(.leading, 14)
                                    Toggle(loc("Use a separate ID for this subscription"), isOn: $separateID)
                                        .font(.subheadline)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                }
                            }
                            .disabled(isLoading)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color(.secondarySystemGroupedBackground))
                            )
                            .animation(.easeOut(duration: 0.18), value: sendID)
                        } else {
                            Text(loc(sendsID ? "The current device ID will be sent." : "No device ID will be sent."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 4)
                        }
                    }

                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color.red.opacity(0.12))
                            )
                    }

                    // Compact quick-import tiles at the bottom (Android-inspired, Liquid Glass styled)
                    HStack(spacing: 10) {
                        quickActionTile(title: loc("Scan camera"), systemImage: "qrcode.viewfinder") {
                            showScanner = true
                        }
                        PhotosPicker(selection: $photoItem, matching: .images) {
                            QuickActionTileLabel(title: fromImageTitle, systemImage: "photo")
                        }
                        .buttonStyle(.plain)
                        quickActionTile(title: loc("Import file…"), systemImage: "doc") {
                            showFileImporter = true
                        }
                    }

                    let canSubmit = input != .unrecognized && !isLoading
                    Button {
                        Task { await commit() }
                    } label: {
                        HStack(spacing: 8) {
                            if isLoading {
                                ProgressView().tint(.white)
                            }
                            Text(addButtonTitle)
                                .font(.body.weight(.semibold))
                        }
                        .foregroundStyle(canSubmit ? Color.white : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(
                            Capsule()
                                .fill(canSubmit ? Color.accentColor : Color(.secondarySystemGroupedBackground))
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    canSubmit ? Color.clear : Color.primary.opacity(0.08),
                                    lineWidth: 1
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSubmit)
                    .animation(.easeOut(duration: 0.18), value: canSubmit)
                    .padding(.top, 2)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 20)
            }
            .background(
                (store.settings.appearance == .dark || store.settings.appearance == .amoled)
                    ? Color.black.ignoresSafeArea()
                    : Color(.systemGroupedBackground).ignoresSafeArea()
            )
            .navigationTitle(loc("Add"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(loc("Cancel")) { dismiss() }
                }
            }
            .sheet(isPresented: $showScanner) {
                QRScannerView { payload in
                    showScanner = false
                    append(payload)
                }
            }
            .fileImporter(isPresented: $showFileImporter,
                          allowedContentTypes: [.json, .plainText, .yaml, .data]) { result in
                handleFileImport(result)
            }
            .onAppear {
                sendID = store.settings.sendHwid
                if text.isEmpty && !initialText.isEmpty {
                    text = initialText
                }
                if isSubscriptionInput && detent == .height(440) {
                    detent = .height(580)
                }
            }
            .onChange(of: text) { _, _ in
                if !isLoading { pendingID = DeviceID.shortened(UUID().uuidString) }
            }
            .onChange(of: isSubscriptionInput) { _, isSub in
                if isSub && detent == .height(440) {
                    detent = .height(580)
                }
            }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task { await decode(item) }
            }
        }
        .presentationDetents([.height(440), .height(580), .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
    }

    private var addButtonTitle: String {
        switch input {
        case .servers(let servers, _) where servers.count > 1: return "\(loc("Add")) (\(servers.count))"
        default: return loc("Add")
        }
    }

    private func quickActionTile(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            QuickActionTileLabel(title: title, systemImage: systemImage)
        }
        .buttonStyle(.plain)
    }

    /// Live feedback so the user can see the app understood the paste before
    /// committing to it.
    @ViewBuilder
    private var detectionFooter: some View {
        switch input {
        case .servers(let servers, _):
            // Never interpolate a count into a translated noun — plural forms
            // differ per language. "Label: N" reads correctly everywhere.
            Label(servers.count == 1
                  ? "\(loc("Server")): \(servers[0].name)"
                  : "\(loc("Servers found")): \(servers.count)",
                  systemImage: "checkmark.circle")
                .foregroundStyle(.green)
        case .subscription(let url):
            Label("\(loc("Subscription")) · \(URL(string: url)?.host ?? url)",
                  systemImage: "arrow.down.circle")
                .foregroundStyle(.green)
        case .unrecognized where text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
            Text(loc("vless:// · vmess:// · trojan:// · ss:// · hysteria2:// · tuic:// · anytls:// · wireguard:// · https://…/sub"))
        case .unrecognized:
            Label(loc("Not a link or subscription URL"), systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
    }

    private func append(_ payload: String) {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        errorMessage = nil
        text += text.isEmpty ? trimmed : "\n" + trimmed
    }

    private func handleFileImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), data.count <= 4 * 1024 * 1024 else {
                errorMessage = loc("Could not read that file (max 4 MB).")
                return
            }
            let content = String(decoding: data, as: UTF8.self)
            append(content)
        case .failure(let err):
            errorMessage = err.localizedDescription
        }
    }

    private func decode(_ item: PhotosPickerItem) async {
        defer { photoItem = nil }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else {
            errorMessage = loc("Could not read that image.")
            return
        }
        guard let payload = QRCode.decode(from: image) else {
            errorMessage = loc("No QR code found in that image.")
            return
        }
        append(payload)
    }

    private func commit() async {
        errorMessage = nil
        switch input {
        case .servers(let servers, let groups):
            store.addManualServers(servers, groups: groups)
            dismiss()

        case .subscription(let url):
            isLoading = true
            defer { isLoading = false }
            let existing = store.subscriptions.first { $0.url == url }
            let sendsID = existing?.sendsDeviceID(global: store.settings.sendHwid) ?? sendID
            let unique = existing == nil && sendsID && separateID
            let identifier = unique ? pendingID : (sendsID ? DeviceID.hwid(for: existing?.id) : nil)
            do {
                let result = try await SubscriptionFetcher.fetch(
                    url, hwid: identifier, userAgent: store.settings.userAgentOverride)
                guard !result.servers.isEmpty else {
                    errorMessage = loc("The subscription returned no servers.")
                    return
                }
                let name = nameText.isEmpty
                    ? (result.profileTitle ?? URL(string: url)?.host ?? loc("Subscription"))
                    : nameText
                guard let id = store.addOrUpdateSubscription(
                    name: name, url: url,
                    servers: result.servers,
                    groups: result.payload.groups,
                    metadata: result.metadata,
                    format: result.payload.format,
                    skipped: result.payload.skipped,
                    updating: existing?.id
                ) else { return }
                if unique, let identifier { DeviceID.setManual(identifier, for: id) }
                let global = store.settings.sendHwid
                store.mutateSubscription(id: id) { source in
                    if existing == nil {
                        source.sendHWID = sendsID == global ? nil : sendsID
                    }
                    if result.metadata.hwidStatus == .notSupported { source.sendHWID = false }
                }
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }

        case .unrecognized:
            errorMessage = loc("Not a link or subscription URL")
        }
    }
}

private struct QuickActionTileLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.tint)
                .frame(height: 24)
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 76)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }
}
