import CallKit
import CoreLocation
import Foundation
import UIKit
import EmbedLinkCore

/// The real `PlatformServices` for iOS.
@MainActor
final class AppServices: NSObject, PlatformServices {
    weak var model: AppModel?
    private let audio = AudioService()
    private let location = LocationService()
    private let calls = CallService()
    private lazy var ble = BLETransport()
    // Camera-adapter MIDI (v0.10) or the plain cable through usbmux (v0.12), whichever is plugged in.
    private lazy var usb = FirstReadyTransport([MIDITransport(), MuxTransport()])
    private let haptics = UIImpactFeedbackGenerator(style: .light)

    override init() {
        super.init()
        // CallKit refused the call (e.g. unavailable in this region): show the in-app call screen.
        calls.onFailure = { [weak self] name in self?.model?.fallbackCall = name }
    }

    func makeBLETransport() -> LinkTransport? { ble }
    func makeUSBTransport() -> LinkTransport? { usb }

    func setKeepAlive(_ on: Bool) { audio.setKeepAlive(on) }
    func startAlarm(_ sound: AlarmSound, custom: URL?) { audio.startAlarm(sound, custom: custom) }
    func stopAlarm() { audio.stopAlarm() }

    func startMicrophone(_ onSamples: @escaping @MainActor ([Float], Double) -> Void) -> Bool {
        audio.startMicrophone(onSamples)
    }
    func stopMicrophone() { audio.stopMicrophone() }

    func startLocation(_ onFix: @escaping @MainActor (GPSFix) -> Void) { location.start(onFix) }
    func stopLocation() { location.stop() }

    func reportIncomingCall(name: String) -> Bool { calls.reportIncoming(name: name) }

    func tap() { haptics.impactOccurred() }

    func uploadToWigle(csv: Data, fileName: String, token: String) async throws -> String {
        try await WigleUploader.upload(csv: csv, fileName: fileName, encodedToken: token)
    }

    /// v0.14 Update: GitHub API + release downloads (redirects to objects.githubusercontent.com are followed).
    func fetch(_ url: URL, progress: (@MainActor (Double) -> Void)?) async throws -> Data {
        var req = URLRequest(url: url, timeoutInterval: 60)
        req.setValue("EmbedLink", forHTTPHeaderField: "User-Agent")
        if url.host == "api.github.com" { req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept") }
        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw LinkError.badReply("HTTP \(http.statusCode) from \(url.host ?? "server")")
        }
        let total = response.expectedContentLength
        var data = Data()
        if total > 0 { data.reserveCapacity(Int(total)) }
        var buf = [UInt8]()
        buf.reserveCapacity(65536)
        for try await b in bytes {
            buf.append(b)
            if buf.count == 65536 {
                data.append(contentsOf: buf)
                buf.removeAll(keepingCapacity: true)
                if total > 0 { progress?(Double(data.count) / Double(total)) }
            }
        }
        data.append(contentsOf: buf)
        progress?(1)
        return data
    }
}

/// 1 Hz GPS while the device wants it (`gps.want`) or while wardriving.
@MainActor
final class LocationService: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var onFix: (@MainActor (GPSFix) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .otherNavigation
    }

    func start(_ onFix: @escaping @MainActor (GPSFix) -> Void) {
        self.onFix = onFix
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse: manager.requestAlwaysAuthorization()
        default: break
        }
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.pausesLocationUpdatesAutomatically = false
        manager.startUpdatingLocation()
    }

    func stop() {
        onFix = nil
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last, l.horizontalAccuracy >= 0 else { return }
        let fix = GPSFix(lat: l.coordinate.latitude, lon: l.coordinate.longitude, alt: l.altitude,
                         acc: l.horizontalAccuracy, speed: max(0, l.speed), timestamp: l.timestamp)
        Task { @MainActor in self.onFix?(fix) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            if self.onFix != nil { self.manager.startUpdatingLocation() }
        }
    }
}

/// Fake Call via CallKit (no PushKit). Answer/decline just end the call.
@MainActor
final class CallService: NSObject, CXProviderDelegate {
    private let provider: CXProvider

    override init() {
        let config = CXProviderConfiguration()
        config.supportsVideo = false
        config.maximumCallsPerCallGroup = 1
        config.supportedHandleTypes = [.generic]
        config.includesCallsInRecents = false
        provider = CXProvider(configuration: config)
        super.init()
        provider.setDelegate(self, queue: nil)
    }

    /// Returns false only if CallKit is known to be unusable (e.g. region restrictions);
    /// errors reported asynchronously are handled by `onFailure`.
    var onFailure: ((String) -> Void)?

    func reportIncoming(name: String) -> Bool {
        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: name)
        update.localizedCallerName = name
        update.hasVideo = false
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false
        provider.reportNewIncomingCall(with: UUID(), update: update) { [weak self] error in
            guard error != nil else { return }
            Task { @MainActor in self?.onFailure?(name) }
        }
        return true
    }

    nonisolated func providerDidReset(_ provider: CXProvider) {}

    nonisolated func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        action.fulfill()
        // Pretend the call connected, then hang up after a while.
        let id = action.callUUID
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
            provider.reportCall(with: id, endedAt: Date(), reason: .remoteEnded)
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        action.fulfill()
    }
}

enum WigleUploader {
    struct UploadError: Error, CustomStringConvertible {
        var description: String
    }

    /// POST https://api.wigle.net/api/v2/file/upload with the user's "Encoded for use" token.
    static func upload(csv: Data, fileName: String, encodedToken: String) async throws -> String {
        guard let url = URL(string: "https://api.wigle.net/api/v2/file/upload") else { throw UploadError(description: "bad URL") }
        let boundary = "EmbedLink-\(UUID().uuidString)"
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\n".utf8))
        body.append(Data("Content-Type: text/csv\r\n\r\n".utf8))
        body.append(csv)
        body.append(Data("\r\n--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"donate\"\r\n\r\non\r\n".utf8))
        body.append(Data("--\(boundary)--\r\n".utf8))
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Basic \(encodedToken)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await URLSession.shared.upload(for: req, from: body)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let text = String(decoding: data, as: UTF8.self)
        guard (200..<300).contains(code), !text.contains("\"success\":false") else {
            throw UploadError(description: "HTTP \(code): \(text.prefix(120))")
        }
        return text
    }
}
