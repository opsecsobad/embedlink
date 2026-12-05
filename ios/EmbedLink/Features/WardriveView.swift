import SwiftUI
import MapKit
import EmbedLinkCore

/// Wardrive tab (emulator `pgDrive` + `drawDriveStats`).
struct WardriveView: View {
    @Environment(AppModel.self) private var model
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var shareItem: ShareFile?
    @State private var picking = false

    private func fitToNetworks() {
        guard let b = model.wardrive.bounds else { return }
        let center = CLLocationCoordinate2D(latitude: (b.minLat + b.maxLat) / 2, longitude: (b.minLon + b.maxLon) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max(0.004, (b.maxLat - b.minLat) * 1.4),
                                    longitudeDelta: max(0.004, (b.maxLon - b.minLon) * 1.4))
        camera = .region(MKCoordinateRegion(center: center, span: span))
    }

    var body: some View {
        let w = model.wardrive
        Page(title: "Wardrive") {
            ZStack(alignment: .bottomLeading) {
                Map(position: $camera) {
                    UserAnnotation()
                    if w.trail.count > 1 {
                        MapPolyline(coordinates: w.trail.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) })
                            .stroke(Color.elAccent.opacity(0.7), lineWidth: 3)
                    }
                    ForEach(w.networks.filter { $0.lat != nil }) { n in
                        Annotation(n.ssid.isEmpty ? n.bssid : n.ssid,
                                   coordinate: CLLocationCoordinate2D(latitude: n.lat ?? 0, longitude: n.lon ?? 0),
                                   anchor: .center) {
                            Circle().fill(Color.security(n.bucket)).frame(width: 10, height: 10)
                        }
                        .annotationTitles(.hidden)
                    }
                    if let f = model.lastFix, model.useSimulator {
                        Annotation("", coordinate: CLLocationCoordinate2D(latitude: f.lat, longitude: f.lon)) {
                            Circle().fill(Color.elBlue).frame(width: 16, height: 16).overlay(Circle().stroke(.white, lineWidth: 3))
                        }
                    }
                }
                .mapStyle(.standard(pointsOfInterest: .excludingAll))
                .frame(height: 260)
                if !w.running && w.networks.isEmpty {
                    Text("Tap Start to begin").font(.subheadline.weight(.semibold)).foregroundStyle(Color.elMute)
                        .padding(8).background(.ultraThinMaterial, in: Capsule())
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                HStack(spacing: 8) {
                    ForEach(["OPEN", "WPA2", "WPA3", "WEP"], id: \.self) { s in
                        HStack(spacing: 3) {
                            Circle().fill(Color.security(s)).frame(width: 7, height: 7)
                            Text(s)
                        }
                    }
                }
                .font(.system(size: 11))
                .padding(6)
                .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                .padding(8)
            }
            .frame(height: 260)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .onChange(of: model.lastFix) { _, f in
                guard let f, model.useSimulator, model.wardrive.running else { return }
                camera = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: f.lat, longitude: f.lon),
                                                    latitudinalMeters: 400, longitudinalMeters: 400))
            }

            HStack(spacing: 10) {
                stat("Networks", w.networks.count)
                stat("Open", w.openCount)
                stat("WPA3", w.wpa3Count)
            }
            Card {
                HStack {
                    Text("Level \(w.level)").font(.body.weight(.semibold))
                    Spacer()
                    Text("\(w.xp) XP").font(.footnote).foregroundStyle(Color.elMute)
                }
                Meter(value: w.levelProgress, gradient: [Color(hex: "#64d2ff"), .elPurple]).padding(.top, 8)
                FlowLayout {
                    if w.achievements.isEmpty {
                        Text("No achievements yet").font(.footnote).foregroundStyle(Color.elMute)
                    }
                    ForEach(w.achievements, id: \.self) { a in Chip(title: "🏆 \(a.title)") }
                }
                .padding(.top, 10)
            }
            BigButton(title: w.running ? "Stop wardriving" : "Start wardriving", color: w.running ? .elRed : .elBlue) {
                model.toggleWardrive()
            }
            SectionHeader("Past drives")
            HStack(spacing: 10) {
                BigButton(title: model.wardriveImporting ? "Loading…" : "Load from device", systemImage: "square.and.arrow.down") {
                    model.importWardriveFromDevice()
                }.disabled(!model.isConnected || model.wardriveImporting)
                BigButton(title: "Import CSV", secondary: true, systemImage: "doc") { picking = true }
            }
            if !w.networks.isEmpty && !w.running {
                BigButton(title: "Clear map", color: .elRed, secondary: true, systemImage: "trash") { model.clearWardriveMap() }
            }
            Footnote("Wardrove on the T-Embed by itself? The networks are saved there as a WiGLE CSV (BruceWardriving). Load from device pulls them onto the map. Import CSV reads a WiGLE file from your iPhone.")
            HStack(spacing: 10) {
                BigButton(title: "Upload to WiGLE", secondary: true) { model.uploadToWigle() }
                BigButton(title: "Share CSV", secondary: true, systemImage: "square.and.arrow.up") {
                    if let csv = model.latestWardriveCSV() {
                        shareItem = ShareFile.write(name: csv.name, data: csv.data)
                    } else {
                        model.showToast("No wardrive log yet")
                    }
                }
            }
            Footnote("Start wardriving runs Bruce's own GPS › Wardriving with the iPhone as the GPS source (GPS › Config). The phone sends GPS every second. The T-Embed does a normal Wi-Fi scan (no sniffing). Logs save as WiGLE CSV to \(model.storageDefault.defaultLabel).")
        }
        .onChange(of: model.wardrive.networks.count) { _, _ in
            if !model.wardrive.running, model.wardriveLoaded { fitToNetworks() }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .text, .item], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) {
                let n = model.importWardriveCSV(data)
                model.showToast(n > 0 ? "📍 Loaded \(n) networks" : "No new networks in that file")
            }
        }
        .sheet(item: $shareItem) { item in ShareSheet(items: [item.url]) }
    }

    private func stat(_ label: String, _ value: Int) -> some View {
        VStack(spacing: 2) {
            Text("\(value)").font(.system(size: 22, weight: .bold))
            Text(label).font(.footnote).foregroundStyle(Color.elMute)
        }
        .frame(maxWidth: .infinity)
        .padding(10)
        .background(Color.elCard, in: RoundedRectangle(cornerRadius: 14))
    }
}

struct ShareFile: Identifiable {
    let url: URL
    var id: String { url.path }

    static func write(name: String, data: Data) -> ShareFile? {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try data.write(to: u, options: .atomic)
            return ShareFile(url: u)
        } catch { return nil }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
