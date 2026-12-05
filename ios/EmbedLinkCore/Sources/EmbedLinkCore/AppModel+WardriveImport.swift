import Foundation

// Load past wardrive logs onto the map. Driving "locally" on the T-Embed saves a WiGLE CSV to
// /littlefs/BruceWardriving/<timestamp>_wardriving.csv; those networks never reached the phone, so
// the map was empty. These methods pull the device's CSVs (or a CSV from the iPhone) and plot them.
extension AppModel {
    public static let wardriveDir = "/littlefs/BruceWardriving"

    /// Parse one WiGLE CSV and merge its networks onto the map. Returns how many were new.
    @discardableResult
    public func importWardriveCSV(_ data: Data) -> Int {
        let added = wardrive.merge(WigleCSV.parse(String(decoding: data, as: UTF8.self)))
        if added > 0 {
            wardriveLoaded = true
            persistWardriveProgress()
            logActivity("Loaded \(added) networks from a saved drive")
        }
        return added
    }

    /// Pull every wardrive CSV saved on the T-Embed and plot them.
    public func importWardriveFromDevice() {
        guard let link = requireLink() else { return }
        wardriveImporting = true
        Task {
            defer { wardriveImporting = false }
            do {
                let entries = try await link.list(path: Self.wardriveDir)
                let csvs = entries.filter { !$0.isDir && $0.name.lowercased().hasSuffix(".csv") }
                guard !csvs.isEmpty else { showToast("No wardrive logs on the T-Embed yet"); return }
                var total = 0
                for e in csvs {
                    if let d = try? await link.getFile(path: "\(Self.wardriveDir)/\(e.name)") {
                        total += importWardriveCSV(d)
                    }
                }
                showToast(total > 0 ? "📍 Loaded \(total) networks from the T-Embed" : "Map already has these networks")
            } catch {
                showToast("⚠️ Couldn't read wardrive logs: \(error)")
            }
        }
    }

    public func clearWardriveMap() {
        wardrive.networks = []
        wardrive.trail = []
        wardriveLoaded = false
    }
}
