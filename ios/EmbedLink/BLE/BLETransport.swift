import CoreBluetooth
import Foundation
import EmbedLinkCore

/// CoreBluetooth central for the T-Embed's EmbedLink service (PROTOCOL.md §1).
///
/// - Finds the device by the NUS service UUID (also via already-connected / remembered peripherals).
/// - Subscribing to TX hits an encrypted characteristic, so iOS shows the pairing prompt once (bonding).
/// - Writes go out as write-without-response chunks with flow control.
/// - Keeps reconnecting until `stop()`; state restoration lets iOS relaunch us for the link.
@MainActor
final class BLETransport: NSObject, LinkTransport {
    var onReceive: ((Data) -> Void)?
    var onState: ((TransportState) -> Void)?
    private(set) var lastDropReason: String?
    private(set) var state: TransportState = .idle {
        didSet { if state != oldValue { onState?(state) } }
    }
    private(set) var linkRSSI: Int?

    private static let restoreID = "com.embedlink.central"
    private static let lastPeripheralKey = "el.ble.lastPeripheral"
    private let serviceUUID = CBUUID(string: EmbedLinkProtocol.serviceUUID)
    private let rxUUID = CBUUID(string: EmbedLinkProtocol.rxUUID)
    private let txUUID = CBUUID(string: EmbedLinkProtocol.txUUID)

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var rx: CBCharacteristic?
    private var tx: CBCharacteristic?
    private var wanted = false
    private var queue = WritePacker()
    private var rssiTimer: Timer?
    /// The T-Embed no longer knows this iPhone (its flash was erased): iOS keeps the old pairing and refuses to talk
    /// until the user removes it in Settings. Retried slowly, so the app connects by itself once that is done.
    private var stalePairing = false
    /// Encryption refused this many times in a row. Once is just a declined pairing prompt; again and again looks
    /// like an old pairing that iOS did not name as such.
    private var refusals = 0
    private var retryTask: Task<Void, Never>?

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main, options: [
            CBCentralManagerOptionRestoreIdentifierKey: Self.restoreID,
            CBCentralManagerOptionShowPowerAlertKey: true,
        ])
    }

    // MARK: LinkTransport

    func start() {
        wanted = true
        if central.state == .poweredOn { connectOrScan() } else { updateUnavailable() }
    }

    func stop() {
        wanted = false
        stalePairing = false
        refusals = 0
        retryTask?.cancel()
        central.stopScan()
        stopRSSI()
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        peripheral = nil
        rx = nil
        tx = nil
        queue.removeAll()
        state = .idle
    }

    func write(_ data: Data) {
        guard let p = peripheral, let rx else { return }
        // Lines waiting for the radio are packed back to back (see WritePacker): fewer packets per upload.
        queue.append(data, max: p.maximumWriteValueLength(for: .withoutResponse))
        pump(p, rx)
    }

    // MARK: internals

    private func pump(_ p: CBPeripheral, _ rx: CBCharacteristic) {
        while !queue.isEmpty && p.canSendWriteWithoutResponse {
            if let d = queue.popFirst() { p.writeValue(d, for: rx, type: .withoutResponse) }
        }
    }

    private func updateUnavailable() {
        switch central.state {
        case .poweredOff: state = .unavailable("Bluetooth is off")
        case .unauthorized: state = .unavailable("Bluetooth permission denied — allow it in Settings")
        case .unsupported: state = .unavailable("Bluetooth LE not supported")
        default: state = wanted ? .scanning : .idle
        }
    }

    private func connectOrScan() {
        guard wanted, peripheral == nil || peripheral?.state == .disconnected else { return }
        // 1. Already connected to the system (e.g. bonded HID link).
        if let p = central.retrieveConnectedPeripherals(withServices: [serviceUUID]).first {
            return connect(p)
        }
        // 2. The one we used last time.
        if let s = UserDefaults.standard.string(forKey: Self.lastPeripheralKey), let id = UUID(uuidString: s),
           let p = central.retrievePeripherals(withIdentifiers: [id]).first {
            connect(p)  // pending connect never times out; also scan in case it changed address
        }
        if peripheral == nil { state = .scanning }
        central.scanForPeripherals(withServices: [serviceUUID], options: nil)
    }

    private func connect(_ p: CBPeripheral) {
        peripheral = p
        p.delegate = self
        if !stalePairing { state = .connecting }
        central.connect(p, options: nil)
    }

    private func startRSSI() {
        stopRSSI()
        rssiTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let p = self?.peripheral, p.state == .connected else { return }
                p.readRSSI()
            }
        }
    }

    private func stopRSSI() {
        rssiTimer?.invalidate()
        rssiTimer = nil
        linkRSSI = nil
    }

    /// Looks for the T-Embed again without hiding the "Forget This Device" message.
    private func retryAfterForget() {
        guard peripheral == nil else { return }
        central.scanForPeripherals(withServices: [serviceUUID], options: nil)
    }

    private func noteFailure(_ error: Error?) {
        if let e = error as? CBError, e.code == .peerRemovedPairingInformation { stalePairing = true }
        if let e = error as? CBATTError, e.code == .insufficientEncryption || e.code == .insufficientAuthentication {
            refusals += 1
            if refusals >= 3 { stalePairing = true }
        }
    }

    private func linkLost() {
        rx = nil
        tx = nil
        queue.removeAll()
        stopRSSI()
        if wanted, stalePairing {
            let name = peripheral?.name ?? "the T-Embed"
            state = .unavailable("Bluetooth pairing doesn’t match any more (this happens after the T-Embed is erased). In "
                + "Settings › Bluetooth, tap ⓘ next to “\(name)” › Forget This Device, then come back here.")
            peripheral = nil
            central.stopScan()
            retryTask?.cancel()
            retryTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(6))
                guard !Task.isCancelled, let self, self.wanted, self.central.state == .poweredOn else { return }
                self.retryAfterForget()
            }
        } else if wanted, let p = peripheral {
            state = .connecting
            central.connect(p, options: nil)  // reconnects when back in range
            central.scanForPeripherals(withServices: [serviceUUID], options: nil)
        } else {
            peripheral = nil
            state = .idle
        }
    }
}

// MARK: - CBCentralManagerDelegate

extension BLETransport: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            if central.state == .poweredOn {
                if wanted { connectOrScan() } else { state = .idle }
            } else {
                if central.state == .poweredOff, peripheral != nil { linkLost() }
                updateUnavailable()
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        MainActor.assumeIsolated {
            if let ps = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral], let p = ps.first {
                peripheral = p
                p.delegate = self
                wanted = true
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        MainActor.assumeIsolated {
            guard wanted, self.peripheral == nil || self.peripheral?.state != .connected else { return }
            central.stopScan()
            if let old = self.peripheral, old.identifier != peripheral.identifier { central.cancelPeripheralConnection(old) }
            connect(peripheral)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            central.stopScan()
            UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: Self.lastPeripheralKey)
            self.peripheral = peripheral
            peripheral.delegate = self
            peripheral.discoverServices([serviceUUID])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            noteFailure(error)
            linkLost()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            guard self.peripheral == nil || self.peripheral?.identifier == peripheral.identifier else { return }
            if let e = error as? CBError { lastDropReason = "\(e.localizedDescription) [\(e.code.rawValue)]" }
            else { lastDropReason = error?.localizedDescription }
            noteFailure(error)
            linkLost()
        }
    }
}

// MARK: - CBPeripheralDelegate

extension BLETransport: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard let s = peripheral.services?.first(where: { $0.uuid == serviceUUID }) else {
                central.cancelPeripheralConnection(peripheral)
                return
            }
            peripheral.discoverCharacteristics([rxUUID, txUUID], for: s)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            for c in service.characteristics ?? [] {
                if c.uuid == rxUUID { rx = c }
                if c.uuid == txUUID { tx = c }
            }
            guard let tx, rx != nil else {
                central.cancelPeripheralConnection(peripheral)
                return
            }
            // TX requires encryption: this triggers pairing/bonding on first use.
            peripheral.setNotifyValue(true, for: tx)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard characteristic.uuid == txUUID else { return }
            if error != nil || !characteristic.isNotifying {
                // Pairing declined or failed: drop and retry later.
                noteFailure(error)
                central.cancelPeripheralConnection(peripheral)
                return
            }
            stalePairing = false
            refusals = 0
            startRSSI()
            peripheral.readRSSI()
            state = .ready
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard characteristic.uuid == txUUID, error == nil, let v = characteristic.value else { return }
            onReceive?(v)
        }
    }

    nonisolated func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            if let rx { pump(peripheral, rx) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        MainActor.assumeIsolated {
            let v = RSSI.intValue
            if error == nil, v < 0, v > -127 { linkRSSI = v }
        }
    }
}
