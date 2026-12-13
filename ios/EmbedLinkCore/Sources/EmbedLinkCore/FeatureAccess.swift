import Foundation

/// How the phone reaches the T-Embed right now.
public enum LinkKind: String, Sendable {
    case none, bluetooth, cable
}

/// Which features the app offers on which link (v0.13).
///
/// - **Cable** (no-adapter usbmux or camera-adapter MIDI): the T-Embed is the iPhone's antenna. The link doesn't
///   use Bluetooth, so Bruce's Bluetooth and Wi-Fi features get the radio and the RAM and the phone stays in
///   control. Everything is offered except what needs the T-Embed's USB port, which the cable occupies.
/// - **Bluetooth**: only what runs beside the Bluetooth link without dropping it: IR, Sub-GHz, NFC/RFID, files,
///   GPS and wardriving, wire tools, settings, and the phone-side tiles.
/// - **None**: nothing; the app shows "T-Embed not connected".
public enum FeatureAccess {
    /// Bruce menu paths (prefixes) that are fine over Bluetooth. Everything else in Bruce's tree is cable only.
    public static let bluetoothPaths: [[String]] = [
        ["RF"], ["IR"], ["RFID"],
        ["GPS", "Wardriving", "Scan WiFi Networks"], ["GPS", "GPS Tracker"], ["GPS", "Config"],
        ["Files"], ["JS Interpreter"], ["Clock"],
        ["Others", "QRCodes"], ["Others", "Microphone"], ["Others", "BadUSB & HID"], ["Others", "iButton"],
        ["Wire Tools"], ["NRF24"], ["LoRa"], ["FM"],
        ["WiFi", "Connect to Wifi"], ["WiFi", "Scan Hosts"], ["WiFi", "Config", "Change MAC"],
        ["BLE", "BLE Scan"],  // runs on the link's own stack (v0.5 radio sharing)
        ["iPhone"], ["Config"],
    ]
    /// Exceptions inside the Bluetooth prefixes above: they start their own Bluetooth stack.
    public static let bluetoothBlocked: [[String]] = [
        ["RFID", "PN532 BLE"], ["iPhone", "Phone Link"],
    ]
    /// Bruce features that need the T-Embed's USB port as a USB device: impossible while a cable link holds it.
    public static let cableBlocked: [[String]] = [
        ["Others", "BadUSB & HID"],
    ]

    /// Home tiles (by id) and where they work.
    public enum Tile: String, CaseIterable, Sendable {
        case keyboard, wheel, findPhone, subGhz, nfc, viz, knob, call, evilPortal, appStore, system, files, lockLook, settings
    }

    public static func allows(_ tile: Tile, on link: LinkKind) -> Bool {
        switch link {
        case .none: return tile == .settings
        case .bluetooth: return tile != .evilPortal && tile != .appStore
        case .cable: return tile != .keyboard  // the keyboard and mouse use the USB port
        }
    }

    /// Is this Bruce menu path offered on this link? Navigation rows ("Back", "Main Menu") always are.
    public static func allows(_ path: [String], on link: LinkKind) -> Bool {
        guard let last = path.last else { return link != .none }
        if BruceMenu.isNavigation(last) { return true }
        switch link {
        case .none: return false
        case .cable: return !cableBlocked.contains { path.starts(with: $0) }
        case .bluetooth:
            if bluetoothBlocked.contains(where: { path.starts(with: $0) }) { return false }
            // allowed if the path is inside an allowed prefix, or is a branch leading to one
            return bluetoothPaths.contains { path.starts(with: $0) || $0.starts(with: path) }
        }
    }

    /// How many leaf features the cable adds over Bluetooth (for the "plug in the cable" hint).
    public static func cableOnlyCount(in root: BruceTreeNode?) -> Int {
        guard let root else { return 0 }
        var n = 0
        func walk(_ node: BruceTreeNode, _ path: [String]) {
            for k in node.items {
                let p = path + [k.name]
                if k.isLeaf {
                    if allows(p, on: .cable) && !allows(p, on: .bluetooth) { n += 1 }
                } else {
                    walk(k, p)
                }
            }
        }
        walk(root, [])
        return n
    }
}
