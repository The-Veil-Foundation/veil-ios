import Foundation

/// Turns what the store knows into what Veil Core runs on iOS.
extension ServerStore {

    /// Resolves `activeID` (a server or a group) into the concrete `ProxyConfig`
    /// that `VeilCoreProfileBuilder` will build as the primary outbound.
    func resolvedActiveServer(for activeID: UUID?) -> ProxyConfig? {
        guard let activeID else { return nil }
        if let server = server(withID: activeID) {
            return server
        }
        if let group = group(withID: activeID) {
            let groupMembers = members(of: group).filter(VeilCoreProfileBuilder.supports)
            if group.kind == .selector {
                return groupMembers.first { $0.id == group.selectedID } ?? groupMembers.first
            }
            // URLTest group -> build a synthetic balancer server wrapping its members.
            guard let first = groupMembers.first else { return nil }
            var synthetic = first
            synthetic.id = group.id
            synthetic.name = group.name
            if groupMembers.count > 1 {
                synthetic.alternates = Array(groupMembers.dropFirst())
            }
            return synthetic
        }
        return nil
    }

    /// Builds the Veil Core profile JSON for `activeID`.
    func mobileProfileJSON(activeID: UUID?) throws -> String {
        guard let active = resolvedActiveServer(for: activeID) else {
            throw VeilCoreBridge.CoreError(message: "No server selected.")
        }
        return try VeilCoreProfileBuilder.mobileProfileJSON(
            active: active,
            allServers: allServers,
            settings: settings
        )
    }

    /// Builds the `options` JSON string for `rv_start` / `rv_reconfigure`.
    func mobileOptionsJSON() -> String {
        let opts = VeilCoreProfileBuilder.mobileOptions(
            settings: settings,
            statsPath: AppGroup.statsURL.path,
            logDir: AppGroup.logsDirectory.path,
            fakeDnsPath: AppGroup.fakeDnsURL.path
        )
        guard let data = try? JSONSerialization.data(withJSONObject: opts, options: [.sortedKeys]) else {
            return "{}"
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// The sidecar the extension reads beside `veil-config.json`.
    func tunnelSession(for activeID: UUID?) -> TunnelSession {
        var session = TunnelSession()
        let picked = resolvedActiveServer(for: activeID)
        session.serverID = activeID
        session.serverName = picked?.name ?? group(withID: activeID)?.name ?? ""
        session.serverAddress = picked?.address ?? "127.0.0.1"
        session.profileRemarks = picked?.id.uuidString ?? ""
        session.mtu = settings.tunnelMTU
        session.ipv6Enabled = settings.ipv6Enabled
        session.dnsServers = settings.effectiveDNSServers
        session.excludedAddresses = Self.literalAddresses(of: allServers)
        if settings.routingPreset.bypassesLAN {
            session.excludedRanges = RoutingPreset.privateCIDRs
                .filter { !$0.hasPrefix("127.") && $0 != "::1/128" }
        }
        session.optionsJSON = mobileOptionsJSON()
        session.isEnglish = (settings.language != .ru)
        return session
    }

    /// Whether anything in routing/DNS names `geosite:` or `geoip:`.
    var routingNeedsGeoAssets: Bool {
        let rules = settings.customRules + settings.routingPreset.builtInRules(blockAds: settings.blockAds)
        let dnsDomains = settings.dns.rules.flatMap(\.domains)
        return rules.contains { rule in
            rule.domains.contains { $0.lowercased().hasPrefix("geosite:") }
                || rule.ips.contains { $0.lowercased().hasPrefix("geoip:") }
        } || dnsDomains.contains { $0.lowercased().hasPrefix("geosite:") }
    }

    static func literalAddresses(of servers: [ProxyConfig], limit: Int = 256) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for server in servers {
            for address in server.allAddresses where IPRange(address) != nil {
                guard seen.insert(address).inserted else { continue }
                result.append(address)
                if result.count == limit { return result }
            }
        }
        return result
    }
}

// MARK: - Groups as the list sees them

extension ServerStore {

    func group(withID id: UUID?) -> ServerGroup? {
        guard let id else { return nil }
        return allGroups.first { $0.id == id }
    }

    func isOwnGroup(_ id: UUID) -> Bool {
        settings.serverGroups.contains { $0.id == id }
    }

    func members(of group: ServerGroup) -> [ProxyConfig] {
        let servers = allServers
        return group.memberIDs.compactMap { id in servers.first { $0.id == id } }
    }

    /// All Veil protocols are natively supported by `veil-core`.
    func canRun(_ id: UUID?) -> Bool {
        guard let id else { return false }
        if let group = group(withID: id) {
            return members(of: group).contains(where: VeilCoreProfileBuilder.supports)
        }
        guard let server = server(withID: id) else { return false }
        return VeilCoreProfileBuilder.supports(server)
    }
}

extension ServerStore {

    func setSelectedMember(_ memberID: UUID?, groupID: UUID) {
        if let index = settings.serverGroups.firstIndex(where: { $0.id == groupID }) {
            settings.serverGroups[index].selectedID = memberID
            save()
            return
        }
        guard let sub = subscriptions.first(where: { $0.declaredGroups.contains { $0.id == groupID } })
        else { return }
        mutateSubscription(id: sub.id) { sub in
            guard var groups = sub.groups,
                  let index = groups.firstIndex(where: { $0.id == groupID }) else { return }
            groups[index].selectedID = memberID
            sub.groups = groups
        }
    }
}
