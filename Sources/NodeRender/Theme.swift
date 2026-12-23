import AppKit
import CoreText
import NodeCore

extension NSColor {
    public convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// Chimera's look: machined graphite and brushed silver (the palette of ChimeraLink's UI), with
/// chimeraNODE's green where the other apps use ice.
public enum Theme {
    public static let graphite = NSColor(hex: 0x1B1E21)
    public static let canvas = NSColor(hex: 0x17191C)
    public static let header = NSColor(hex: 0x1D2024)
    public static let panel = NSColor(hex: 0x22262A)
    public static let panel2 = NSColor(hex: 0x262A2F)
    public static let well = NSColor(hex: 0x15181A)
    public static let edge = NSColor(hex: 0x30353A)
    public static let edgeSoft = NSColor(hex: 0x292D32)
    public static let edgeHover = NSColor(hex: 0x4A5158)
    public static let silver = NSColor(hex: 0xDADDE0)
    public static let pewter = NSColor(hex: 0x8F969D)
    public static let lead = NSColor(hex: 0x636A71)
    public static let gridDot = NSColor(hex: 0x2B3035)
    public static let gridMajor = NSColor(hex: 0x353B41)
    public static let link = NSColor(hex: 0x5D656D)

    /// chimeraNODE green: the lit node in the middle of the icon.
    public static let green = NSColor(hex: 0x8EE6AB)
    public static let ice = NSColor(hex: 0x93D4EE)
    public static let amber = NSColor(hex: 0xE2B062)
    public static let brick = NSColor(hex: 0xDC7462)
    public static let violet = NSColor(hex: 0xB9A4F2)
    public static let rose = NSColor(hex: 0xEE9CC2)
    public static let slate = NSColor(hex: 0x9AA3AB)

    public static func color(named name: String?) -> NSColor? {
        switch name {
        case "green": return green
        case "ice": return ice
        case "amber": return amber
        case "brick": return brick
        case "violet": return violet
        case "rose": return rose
        case "slate": return slate
        default: return nil
        }
    }

    public static func symbol(for kind: NodeKind, formula: Bool = false) -> String {
        switch kind {
        case .note: return "text.alignleft"
        case .value: return formula ? "function" : "number"
        case .table: return "tablecells"
        case .source: return "link"
        case .group: return "square.dashed"
        case .image: return "photo"
        }
    }
}

/// Archivo, Chimera's typeface (SIL OFL 1.1), with the system fonts for body text.
public enum Fonts {
    private static var registered = false
    private static var available = false
    private static var cache: [String: NSFont] = [:]
    private static let lock = NSLock()

    /// Registers Archivo from the app bundle (or the source tree when run from a build folder).
    public static func register() {
        lock.lock(); defer { lock.unlock() }
        guard !registered else { return }
        registered = true
        var candidates: [URL] = []
        if let r = Bundle.main.resourceURL { candidates.append(r.appendingPathComponent("Archivo.ttf")) }
        let exe = URL(fileURLWithPath: CommandLine.arguments.first ?? "").resolvingSymlinksInPath()
        var dir = exe.deletingLastPathComponent()
        for _ in 0..<6 {
            candidates.append(dir.appendingPathComponent("Resources/Archivo.ttf"))
            candidates.append(dir.appendingPathComponent("../Resources/Archivo.ttf"))
            dir = dir.deletingLastPathComponent()
        }
        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            var error: Unmanaged<CFError>?
            if CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) || NSFont(name: "Archivo-SemiBold", size: 12) != nil {
                available = NSFont(name: "Archivo-SemiBold", size: 12) != nil
                if available { return }
            }
        }
    }

    /// Archivo at a weight (100–900) and width (62–125 %).
    public static func archivo(_ size: CGFloat, weight: CGFloat = 600, width: CGFloat = 100) -> NSFont {
        register()
        let key = "\(size)|\(weight)|\(width)"
        lock.lock()
        if let f = cache[key] { lock.unlock(); return f }
        lock.unlock()
        var font: NSFont
        if available, let base = NSFont(name: "Archivo-SemiBold", size: size) {
            let wght = NSNumber(value: 0x7767_6874), wdth = NSNumber(value: 0x7764_7468)
            let d = base.fontDescriptor.addingAttributes([.variation: [wght: NSNumber(value: Double(weight)), wdth: NSNumber(value: Double(width))]])
            font = NSFont(descriptor: d, size: size) ?? base
        } else {
            let w: NSFont.Weight = weight >= 650 ? .bold : (weight >= 560 ? .semibold : (weight >= 480 ? .medium : .regular))
            font = .systemFont(ofSize: size, weight: w)
        }
        lock.lock(); cache[key] = font; lock.unlock()
        return font
    }

    public static func ui(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont { .systemFont(ofSize: size, weight: weight) }
    public static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont { .monospacedSystemFont(ofSize: size, weight: weight) }
    public static func digits(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont { .monospacedDigitSystemFont(ofSize: size, weight: weight) }
}
