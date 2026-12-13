import Foundation

// v0.13 antenna mode: over the cable the T-Embed runs every feature for the phone (its screen shows a pixel scene);
// over Bluetooth the app only offers what runs beside the link (FeatureAccess).
extension AppModel {
    /// The link the phone uses right now.
    public var linkKind: LinkKind {
        guard isConnected else { return .none }
        return linkMedium == .usb || useSimulator ? .cable : .bluetooth  // the simulator demos everything
    }

    public func allows(_ tile: FeatureAccess.Tile) -> Bool { FeatureAccess.allows(tile, on: linkKind) }
    public func allows(_ path: [String]) -> Bool { FeatureAccess.allows(path, on: linkKind) }

    /// Polls the text the running feature shows (`scr.text`); unchanged screens cost a tiny reply.
    public func refreshFeatureText() async {
        guard isConnected, let link, deviceInfo?.has("scrtext") == true else { return }
        do {
            let r = try await link.request(Message("scr.text", id: link.makeID(), ["crc": .int(featureCRC)]), timeout: 4)
            if r.bool("same") == true { return }
            featureCRC = r.int("crc") ?? 0
            featureLines = r.fields["lines"]?.arrayValue?.compactMap(\.stringValue) ?? []
        } catch {
            // older firmware or a busy device: keep the last text
        }
    }

    func clearFeatureText() {
        featureLines = []
        featureCRC = 0
    }
}
