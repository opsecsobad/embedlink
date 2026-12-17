import Foundation

/// Platform features the app target provides (AVFoundation, CoreLocation, CallKit, CoreBluetooth…).
/// `AppModel` only talks to this protocol, so all app logic compiles and is tested on Linux
/// with `NullServices`.
@MainActor
public protocol PlatformServices: AnyObject {
    /// Real BLE transport (CoreBluetooth). `nil` where unavailable (tests, previews).
    func makeBLETransport() -> LinkTransport?
    /// USB cable transport (CoreMIDI; T-Embed via a Lightning/USB-C camera adapter). `nil` where unavailable.
    func makeUSBTransport() -> LinkTransport?

    /// Silent audio loop keeping the app alive in the background while connected.
    func setKeepAlive(_ on: Bool)
    /// Loud alarm that ignores the silent switch, at full system volume (restored by `stopAlarm`).
    /// `custom` is an imported sound file to loop instead of the built-in sound.
    func startAlarm(_ sound: AlarmSound, custom: URL?)
    func stopAlarm()

    /// Microphone samples (mono Float) for the visualizer; delivered on the main actor.
    /// Returns false if the mic is unavailable / denied.
    func startMicrophone(_ onSamples: @escaping @MainActor ([Float], Double) -> Void) -> Bool
    func stopMicrophone()

    /// Location fixes for gps.want / wardriving; delivered on the main actor.
    func startLocation(_ onFix: @escaping @MainActor (GPSFix) -> Void)
    func stopLocation()

    /// Shows a CallKit incoming call. Returns false if CallKit is unavailable (the app then shows its own call screen).
    func reportIncomingCall(name: String) -> Bool

    /// Light haptic tap for remote buttons.
    func tap()

    /// Uploads a WiGLE CSV with the user's own encoded API token. Returns a status text.
    func uploadToWigle(csv: Data, fileName: String, token: String) async throws -> String

    /// v0.14: HTTPS GET (GitHub releases, downloads for Update). `progress` gets 0…1 when the size is known.
    func fetch(_ url: URL, progress: (@MainActor (Double) -> Void)?) async throws -> Data
}

extension PlatformServices {
    public func makeUSBTransport() -> LinkTransport? { nil }
    public func fetch(_ url: URL, progress: (@MainActor (Double) -> Void)?) async throws -> Data {
        throw LinkError.badReply("no network on this platform")
    }
}

/// No-op services for tests and previews.
@MainActor
public final class NullServices: PlatformServices {
    public var alarmPlaying: AlarmSound?
    public var keepAlive = false
    public var micOn = false
    public var locationOn = false
    public var calls: [String] = []
    public var callKitAvailable = true
    public private(set) var micCallback: (@MainActor ([Float], Double) -> Void)?
    public private(set) var locationCallback: (@MainActor (GPSFix) -> Void)?

    /// Tests: answers for `fetch` by URL.
    public var fetchResponses: [String: Data] = [:]

    public init() {}
    public func makeBLETransport() -> LinkTransport? { nil }
    public func fetch(_ url: URL, progress: (@MainActor (Double) -> Void)?) async throws -> Data {
        guard let d = fetchResponses[url.absoluteString] else { throw LinkError.badReply("404 \(url.absoluteString)") }
        progress?(1)
        return d
    }
    public func setKeepAlive(_ on: Bool) { keepAlive = on }
    public func startAlarm(_ sound: AlarmSound, custom: URL?) {
        alarmPlaying = sound
        alarmCustom = custom
    }
    public private(set) var alarmCustom: URL?
    public func stopAlarm() { alarmPlaying = nil }
    public func startMicrophone(_ onSamples: @escaping @MainActor ([Float], Double) -> Void) -> Bool {
        micOn = true
        micCallback = onSamples
        return true
    }
    public func stopMicrophone() {
        micOn = false
        micCallback = nil
    }
    public func startLocation(_ onFix: @escaping @MainActor (GPSFix) -> Void) {
        locationOn = true
        locationCallback = onFix
    }
    public func stopLocation() {
        locationOn = false
        locationCallback = nil
    }
    public func reportIncomingCall(name: String) -> Bool {
        calls.append(name)
        return callKitAvailable
    }
    public func tap() {}
    public func uploadToWigle(csv: Data, fileName: String, token: String) async throws -> String { "demo" }
}
