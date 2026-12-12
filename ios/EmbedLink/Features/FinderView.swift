import SwiftUI
import EmbedLinkCore

/// Finder tab (emulator `pgFinder`): radar + list, then the hot/cold gauge while tracking.
struct FinderView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let d = model.trackedDevice, let t = model.tracking {
            TrackingView(device: d, track: t)
        } else {
            Page(title: "Finder") {
                Radar(devices: model.foundDevices, scanning: model.finderScanning)
                    .frame(maxWidth: .infinity)
                BigButton(title: model.finderScanning ? "Scanning…" : model.foundDevices.isEmpty ? "Scan for Bluetooth devices" : "Scan again") {
                    model.scanBluetooth()
                }
                SectionHeader("Nearby · tap to find it")
                Rows {
                    if model.foundDevices.isEmpty { RowView(title: "No devices yet").foregroundStyle(Color.elMute) }
                    ForEach(Array(model.foundDevices.enumerated()), id: \.element.id) { i, d in
                        if i > 0 { RowDivider() }
                        Button { model.track(d) } label: {
                            HStack(spacing: 12) {
                                Text(d.emoji).font(.system(size: 24))
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(d.name).lineLimit(1)
                                    Meter(value: Heat.of(rssi: d.rssi), color: .heat(Heat.of(rssi: d.rssi))).frame(width: 120)
                                }
                                Spacer()
                                Text("\(d.rssi) dBm").font(Pix.font(14)).foregroundStyle(Color.elMute)
                                Image(systemName: "chevron.right").font(Pix.font(14, .bold)).foregroundStyle(Color.elMute)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

struct Radar: View {
    var devices: [FoundDevice]
    var scanning: Bool
    @State private var angle = 0.0

    var body: some View {
        ZStack {
            ForEach([1.0, 0.66, 0.33], id: \.self) { s in
                Circle().stroke(Color.elCard2, lineWidth: 1).frame(width: 200 * s, height: 200 * s)
            }
            if scanning {
                AngularGradient(colors: [Color.elAccent.opacity(0.45), .clear, .clear], center: .center)
                    .clipShape(Circle())
                    .frame(width: 200, height: 200)
                    .rotationEffect(.degrees(angle))
                    .onAppear {
                        angle = 0
                        withAnimation(.linear(duration: 2).repeatForever(autoreverses: false)) { angle = 360 }
                    }
            }
            ForEach(devices) { d in
                let seed = d.mac.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
                let a = Double(seed % 360) * .pi / 180
                let r = min(90, Heat.distance(rssi: d.rssi) * 4.8)
                let q = Heat.of(rssi: d.rssi)
                Circle().fill(Color.heat(q)).frame(width: 10, height: 10)
                    .shadow(color: .heat(q), radius: 4)
                    .offset(x: cos(a) * r, y: sin(a) * r)
            }
            Circle().fill(.white).frame(width: 8, height: 8)
        }
        .frame(width: 200, height: 200)
        .background(Color.elCard, in: Circle())
    }
}

struct TrackingView: View {
    @Environment(AppModel.self) private var model
    let device: FoundDevice
    let track: TrackState

    var body: some View {
        let q = track.heat
        Page(title: "\(device.emoji) \(device.name)") {
            ZStack {
                Circle().stroke(Color.elCard2, lineWidth: 16)
                Circle().trim(from: 0, to: q)
                    .stroke(Color.heat(q), style: StrokeStyle(lineWidth: 16, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: .heat(q).opacity(0.6), radius: 10)
                VStack(spacing: 2) {
                    Text(Heat.label(q)).font(Pix.font(18, .semibold)).foregroundStyle(Color.heat(q))
                    Text("\(track.rssi) dBm").font(.system(size: 30, weight: .bold))
                    Text(track.distanceText).font(Pix.font(14)).foregroundStyle(Color.elMute)
                }
            }
            .frame(width: 220, height: 220)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .animation(.easeOut(duration: 0.3), value: q)
            Text(track.trendText).font(Pix.font(20, .bold)).frame(maxWidth: .infinity)
            Card {
                Text("Walk around. The T-Embed's LED ring shows the same heat and it clicks faster as you get closer, so you can keep your phone in your pocket.")
                    .font(Pix.font(14)).foregroundStyle(Color.elMute)
            }
            BigButton(title: "Stop tracking", secondary: true) { model.stopTracking() }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { model.stopTracking() } label: { Label("Devices", systemImage: "chevron.left") }
            }
        }
    }
}
