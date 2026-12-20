import AppKit
import AVFoundation
import Carbon.HIToolbox
import IOKit.hidsystem
import ServiceManagement

// Private framework behind both the logo and the keyboard controls. No password needed, but a macOS update may break it.
dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW)

// The logo has no public brightness control. macOS keeps a curve for it: pairs of [screen nits, logo nits].
// shortcut: 10 and 1000 are the ends of this Mac's own logo calibration table (ioreg bklb-backlight,
// nits-to-pwm-percentage); read that table at launch if this must run on other models.
let minNits = 10.0, maxNits = 1000.0
let mappingKey = "LEPWMBrightnessNitsMapping"

// Slider calibration. Measured on this Mac (2026-12-12, LED PWM duty at 23 levels, two screen brightnesses):
// the LED does not change below about 80 nits or above about 580-600, and is linear in between.
// The slider spans only that live range, so every step changes the light by the same amount.
// shortcut: fixed numbers from one Mac; re-measure if the slider has dead ends on another model or macOS.
let liveMin = 85.0, liveMax = 575.0
func nits(percent: Double) -> Double { percent < 0.5 ? 0 : liveMin + percent / 100 * (liveMax - liveMin) }
func percent(nits: Double) -> Double { nits <= 0 ? 0 : min(100, max(1, (nits - liveMin) / (liveMax - liveMin) * 100)) }
let fltMax = Double(Float.greatestFiniteMagnitude)

// Apple's own curve, as read from this Mac with nothing overriding it: the logo follows the screen.
let appleCurve = [[0, 0], [0.1, 12.5], [16.84, 12.5], [34.12, 28.62], [50, 45.37], [69.11, 65.52],
                  [140, 150], [300, 300], [600, 1000], [fltMax, 1000]]

// Updates come from this GitHub repo's releases. Installing runs the repo's install script, the same one a
// first-time user runs, so there is a single install path.
let repo = "saringkhan-dev/LogoSwitch"
let installCommand = "curl -fsSL https://raw.githubusercontent.com/\(repo)/main/install.sh | sh"
let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

// Latest released version, nil when GitHub cannot be reached. Calls back on the main thread.
func fetchLatestVersion(then: @escaping (String?) -> Void) {
    let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!
    URLSession.shared.dataTask(with: url) { data, _, _ in
        let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        let tag = json?["tag_name"] as? String
        DispatchQueue.main.async { then(tag.map { $0.hasPrefix("v") ? String($0.dropFirst()) : $0 }) }
    }.resume()
}

func isNewer(_ version: String) -> Bool { version.compare(currentVersion, options: .numeric) == .orderedDescending }

// Undoes Apple's permanent off switch (support.apple.com/149248). Needs admin: macOS asks for the password itself.
let systemOnCommand = "defaults delete com.apple.CoreBrightness LEBacklightMode || true"

// F7 and F9 go back and forward in Safari instead of changing track. This keyboard turns them into the HID usages
// Rewind and Fast Forward (ioreg FnFunctionUsageMap), which macOS reads as previous / next track on a tap; other
// keyboards send Scan Previous / Next Track for the same keys, so both pairs are covered. A media key cannot be a
// hot key, so while the option is on and Safari is in front, the keyboards turn those usages into F18 and F19 (the
// remap that `hidutil property --set UserKeyMapping` makes) and F18 / F19 are hot keys for just that long. In
// every other app the keys stay what they were. That much needs no permission: the app never sees any other key.
// If the user also lets LogoSwitch use Accessibility, the keys work in every app instead: they are remapped all
// the time and a press types Command-[ or Command-], the usual back and forward shortcuts.
// With "Use F1, F2, etc. as standard function keys" on, F7 and F9 are plain F7 and F9 and are left alone; fn-F7
// and fn-F9 are the media keys then.
// shortcut: a crash or `kill` while the keys are remapped leaves F7 and F9 as F18 and F19 until LogoSwitch runs
// again, `--page-keys off`, or logging out; restore from a signal handler if that bites.
// shortcut: a real F18 or F19 key (extended keyboards) also goes back / forward while the remap is in force,
// instead of what the user bound to it; there are no two spare keys macOS knows that no keyboard has.
let pageKeys: [(usages: [UInt64], becomes: UInt64, keyCode: Int, go: String, bracket: String)] =
    [([0xC000000B4, 0xC000000B6], 0x70000006D, kVK_F18, "back", "["),
     ([0xC000000B3, 0xC000000B5], 0x70000006E, kVK_F19, "forward", "]")]
let pageKeySignature: OSType = 0x4C475357

// Sets or clears the remap on each keyboard, in that keyboard's own list, so remaps the user made (for one
// keyboard or for all) stay as they are and a list that is already right is not written. Calling it again is how
// a lost remap or a newly connected keyboard is caught. Returns how many keyboards carry the remap afterwards.
@discardableResult func remapPageKeys(_ on: Bool) -> Int {
    let system = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
    let key = "UserKeyMapping" as CFString, from = "HIDKeyboardModifierMappingSrc", to = "HIDKeyboardModifierMappingDst"
    let ours = pageKeys.flatMap { key in key.usages.map { [from: NSNumber(value: $0), to: NSNumber(value: key.becomes)] } }
    var carrying = 0
    for service in IOHIDEventSystemClientCopyServices(system) as? [IOHIDServiceClient] ?? []  // keyboards and media-key devices
    where IOHIDServiceClientConformsTo(service, 0x01, 0x06) != 0 || IOHIDServiceClientConformsTo(service, 0x0C, 0x01) != 0 {
        let old = IOHIDServiceClientCopyProperty(service, key) as? [[String: Any]] ?? []
        let kept = old.filter { entry in !ours.contains { $0[from] == entry[from] as? NSNumber } }
        let new = on ? kept + ours : kept
        if !(old as NSArray).isEqual(to: new) { IOHIDServiceClientSetProperty(service, key, new as CFArray) }
        let now = IOHIDServiceClientCopyProperty(service, key) as? [[String: Any]] ?? []
        if ours.allSatisfy({ mine in now.contains { $0[from] as? NSNumber == mine[from] } }) { carrying += 1 }
    }
    return carrying
}

// The key that types this character with Command held, in this keyboard layout: the one a Command shortcut for it
// needs. nil when the layout has no such key (German and French have no Command-[).
func commandKey(typing character: String, in layout: TISInputSource) -> CGKeyCode? {
    guard let property = TISGetInputSourceProperty(layout, kTISPropertyUnicodeKeyLayoutData) else { return nil }
    let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
    return data.withUnsafeBytes { bytes in
        (0..<128).first { code in
            var deadKeys: UInt32 = 0, length = 0, typed = [UniChar](repeating: 0, count: 4)
            UCKeyTranslate(bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(code), UInt16(kUCKeyActionDown),
                           UInt32(cmdKey >> 8), UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                           &deadKeys, 4, &length, &typed)
            return String(utf16CodeUnits: typed, count: length) == character
        }.map { CGKeyCode($0) }
    }
}

final class Logo {
    private let client = (NSClassFromString("BrightnessSystemClient") as? NSObject.Type)?.init()

    private func read(_ key: String) -> Any? {
        client?.perform(NSSelectorFromString("copyPropertyForKey:"), with: key)?.takeRetainedValue()
    }

    private func write(_ curve: [[Double]]) {
        _ = client?.perform(NSSelectorFromString("setProperty:forKey:"), with: curve as NSArray, with: mappingKey)
        reapplyScreenBrightness()
    }

    // macOS only recomputes the logo level when the screen brightness is set, so a new curve does nothing
    // until then. Setting the screen to the value it already has is invisible and triggers it.
    private func reapplyScreenBrightness() {
        typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
        typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
        var ids = [CGDirectDisplayID](repeating: 0, count: 8), count: UInt32 = 0
        CGGetOnlineDisplayList(8, &ids, &count)
        guard let builtIn = ids.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 }),
              let lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW),
              let get = dlsym(lib, "DisplayServicesGetBrightness"),
              let set = dlsym(lib, "DisplayServicesSetBrightness") else { return }
        var brightness: Float = 0
        if unsafeBitCast(get, to: Get.self)(builtIn, &brightness) == 0 {
            _ = unsafeBitCast(set, to: Set.self)(builtIn, brightness)
        }
    }

    var available: Bool { read(mappingKey) != nil }

    // Apple's permanent off switch (LEBacklightMode 0). While it is set, the level below has no effect.
    var systemOff: Bool { (read("LEBacklightMode") as? NSNumber)?.intValue == 0 }

    // Fixed logo level in nits, 0 = off. nil = Apple's curve.
    var level: Double? {
        get {
            let logoNits = (read(mappingKey) as? [[NSNumber]])?.compactMap { $0.last?.doubleValue } ?? []
            return Set(logoNits).count == 1 ? logoNits[0] : nil
        }
        set {
            guard let value = newValue else { return write(appleCurve) }
            let nits = value < minNits ? 0 : min(value, maxNits)  // below the calibrated range is off; never above it
            write([[0, nits], [fltMax, nits]])
        }
    }

    // What "on" goes back to after "off". Absent means Apple's curve.
    private var levelBeforeOff: Double? {
        get { UserDefaults.standard.object(forKey: "levelBeforeOff") as? Double }
        set { UserDefaults.standard.set(newValue, forKey: "levelBeforeOff") }
    }

    func toggle() {
        if level == 0 {
            level = levelBeforeOff
        } else {
            levelBeforeOff = level
            level = 0
        }
    }
}

// Keyboard backlight, 0...1. Its methods take plain numbers, so they are called through their C entry points.
// This Mac reports two separately driven zones: the keys (kbd-backlight) and a second light named
// mesa-backlight, Apple's name for the Touch ID sensor. All keys share one circuit, so they cannot differ.
final class Keyboard {
    private let client = (NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type)?.init()

    private lazy var ids: [UInt64] = {
        let list = client?.perform(NSSelectorFromString("copyKeyboardBacklightIDs"))?.takeRetainedValue()
        return (list as? [NSNumber])?.map(\.uint64Value) ?? []
    }()

    var zones: Int { ids.count }

    func set(_ value: Float, zone: Int) {
        typealias Fn = @convention(c) (NSObject, Selector, Float, UInt64) -> Bool
        let sel = NSSelectorFromString("setBrightness:forKeyboard:")
        guard let client, client.responds(to: sel), ids.indices.contains(zone) else { return }
        _ = unsafeBitCast(client.method(for: sel), to: Fn.self)(client, sel, min(max(value, 0), 1), ids[zone])
    }

    var brightness: Float? {
        get {
            typealias Fn = @convention(c) (NSObject, Selector, UInt64) -> Float
            let sel = NSSelectorFromString("brightnessForKeyboard:")
            guard let client, client.responds(to: sel), let id = ids.first else { return nil }
            return unsafeBitCast(client.method(for: sel), to: Fn.self)(client, sel, id)
        }
        set {
            guard let value = newValue else { return }
            for zone in 0..<zones { set(value, zone: zone) }
        }
    }
}

// Loudness around the Mac, 0...1, from the microphone. Nothing is recorded or kept.
final class Mic {
    private let engine = AVAudioEngine()
    private var running = false
    private(set) var level = 0.0

    func start() {
        guard !running else { return }
        let input = engine.inputNode
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { [weak self] buffer, _ in
            guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            var sum: Float = 0
            for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
            let decibels = 10 * log10(Double(sum) / Double(buffer.frameLength) + 1e-12)
            // shortcut: fixed sensitivity, -50 dB (quiet room) is dark and -15 dB (loud) is full; add a
            // sensitivity slider if rooms or microphones differ too much.
            self?.level = min(1, max(0, (decibels + 50) / 35))
        }
        running = (try? engine.start()) != nil
    }

    func stop() {
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        running = false
    }
}

// Brightness 0...1 as a function of seconds since the effect started. The LED takes about half a second to
// follow a jump (measured), so these rhythms are paced for that; anything faster blurs into a steady glow.
enum Effect: String, CaseIterable {
    case steady, blink, heartbeat, breathe, candle, sos, sound

    var title: String {
        switch self {
        case .steady: return "None"
        case .blink: return "Blink"
        case .heartbeat: return "Heartbeat"
        case .breathe: return "Breathe"
        case .candle: return "Candle"
        case .sos: return "SOS"
        case .sound: return "Follow Ambient Sound"
        }
    }

    func value(at t: Double, sound: Double) -> Double {
        switch self {
        case .steady: return 1
        case .blink: return t.truncatingRemainder(dividingBy: 1.6) < 0.8 ? 1 : 0
        case .heartbeat:  // lub, short pause, dub, long rest: 50 beats a minute
            let phase = t.truncatingRemainder(dividingBy: 1.2)
            return phase < 0.22 || (0.4..<0.62).contains(phase) ? 1 : 0
        case .breathe: return 0.5 - 0.5 * cos(2 * .pi * t / 4)
        case .candle:  // a new random height every quarter second; the LED's own fade makes it flicker smoothly
            let noise = sin(Double(Int(t / 0.25)) * 12.9898) * 43758.5453
            return 0.3 + 0.7 * (noise - noise.rounded(.down))
        case .sos:  // Morse ... --- ... then a pause; one unit is 0.4 s
            let pattern = Array("101010001110111011100010101" + "0000000")
            return pattern[Int(t / 0.4) % pattern.count] == "1" ? 1 : 0
        case .sound: return sound
        }
    }
}

// Keyboard effects, 0...1 per zone. They stop at 15% instead of dark so the keys stay readable.
enum KeyEffect: String, CaseIterable {
    case steady, breathe, wave

    var title: String {
        switch self {
        case .steady: return "None"
        case .breathe: return "Breathe"
        case .wave: return "Wave (two zones)"
        }
    }

    func value(at t: Double, zone: Int) -> Double {
        switch self {
        case .steady: return 1
        case .breathe: return 0.15 + 0.85 * (0.5 - 0.5 * cos(2 * .pi * t / 4))
        case .wave:  // each zone runs a third of a cycle behind the one before, so the swell rolls across them
            return 0.15 + 0.85 * (0.5 - 0.5 * cos(2 * .pi * (t / 3 - Double(zone) / 3)))
        }
    }
}

// The menu bar icon: the logo almost as tall as the bar, fainter when the light is dimmer, slashed when off.
// Template images use only their alpha channel, so it still follows the light or dark menu bar.
func statusIcon(lit: Bool, percent: Double, description: String) -> NSImage {
    let symbol = NSImage(systemSymbolName: "apple.logo", accessibilityDescription: nil)!
    let height = NSStatusBar.system.thickness - 2
    let size = NSSize(width: (height * symbol.size.width / symbol.size.height).rounded(), height: height)
    let image = NSImage(size: size, flipped: false) { rect in
        symbol.draw(in: rect, from: .zero, operation: .sourceOver, fraction: lit ? 0.35 + 0.65 * percent / 100 : 0.3)
        if !lit {  // a slash, so off is not mistaken for very dim
            let slash = NSBezierPath()
            slash.move(to: NSPoint(x: rect.width * 0.1, y: rect.height * 0.1))
            slash.line(to: NSPoint(x: rect.width * 0.9, y: rect.height * 0.9))
            slash.lineWidth = 2
            NSColor.black.setStroke()
            slash.stroke()
        }
        return true
    }
    image.isTemplate = true
    image.accessibilityDescription = description
    return image
}

// Scriptable, and how the hardware paths are tested:
//   LogoSwitch --set 50 (percent) | 0 | auto | toggle      LogoSwitch --keyboard 0.3
//   LogoSwitch --icon out.png   renders the menu bar icon (on, half, off) for a look at the drawing
//   LogoSwitch --check-update   prints the installed and the latest released version
//   LogoSwitch --page-keys off  gives F7 and F9 back if the app died with them remapped (on: remap only)
if let i = CommandLine.arguments.firstIndex(of: "--page-keys"), CommandLine.arguments.count > i + 1 {
    let layout = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
    print("keyboards carrying the remap=\(remapPageKeys(CommandLine.arguments[i + 1] == "on"))",
          "Command-[ and Command-] keys in this layout=\(pageKeys.map { commandKey(typing: $0.bracket, in: layout).map { "\($0)" } ?? "none" })")
    exit(0)
}
if CommandLine.arguments.contains("--check-update") {
    fetchLatestVersion { latest in
        print("current=\(currentVersion) latest=\(latest ?? "unreachable") update=\(latest.map(isNewer) ?? false)")
        exit(latest == nil ? 1 : 0)
    }
    RunLoop.main.run()
}
if let i = CommandLine.arguments.firstIndex(of: "--icon"), CommandLine.arguments.count > i + 1 {
    let icons = [statusIcon(lit: true, percent: 100, description: ""), statusIcon(lit: true, percent: 30, description: ""),
                 statusIcon(lit: false, percent: 0, description: "")]
    let sheet = NSImage(size: NSSize(width: 120, height: 40), flipped: false) { _ in
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 120, height: 40).fill()
        for (n, icon) in icons.enumerated() { icon.draw(at: NSPoint(x: CGFloat(8 + n * 38), y: (40 - icon.size.height) / 2), from: .zero, operation: .sourceOver, fraction: 1) }
        return true
    }
    let png = sheet.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?.representation(using: .png, properties: [:])
    try? png?.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
    print("bar thickness=\(NSStatusBar.system.thickness) icon=\(icons[0].size)")
    exit(png == nil ? 1 : 0)
}
if let i = CommandLine.arguments.firstIndex(of: "--set"), CommandLine.arguments.count > i + 1 {
    let logo = Logo()
    if CommandLine.arguments[i + 1] == "toggle" { logo.toggle() }
    else { logo.level = Double(CommandLine.arguments[i + 1]).map(nits(percent:)) }  // not a number means Apple's curve
    print("available=\(logo.available) systemOff=\(logo.systemOff) level=\(logo.level.map { "\($0)" } ?? "auto")")
    exit(logo.available ? 0 : 1)
}
if let i = CommandLine.arguments.firstIndex(of: "--keyboard"), CommandLine.arguments.count > i + 1 {
    let keyboard = Keyboard()
    keyboard.brightness = Float(CommandLine.arguments[i + 1])
    Thread.sleep(forTimeInterval: 0.6)  // the read-back lags the write
    print("keyboard=\(keyboard.brightness.map { "\($0)" } ?? "unavailable")")
    exit(keyboard.brightness == nil ? 1 : 0)
}

// macOS 26 and later track a plain NSSlider without the classic modal loop. Inside a menu that left the menu
// dead the next time it opened (real mouse only: the sliders took no clicks). A subclass that overrides
// mouseDown, even just to call super, gets the classic loop back, and with it the menu kept working.
final class MenuSlider: NSSlider {
    override func mouseDown(with event: NSEvent) { super.mouseDown(with: event) }
}

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let logo = Logo()
    let keyboard = Keyboard()
    let mic = Mic()
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let slider = MenuSlider(value: 100, minValue: 0, maxValue: 100, target: nil, action: #selector(sliderMoved))  // percent
    let keyboardSlider = MenuSlider(value: 0.5, minValue: 0, maxValue: 1, target: nil, action: #selector(keyboardMoved))
    let toggleItem = NSMenuItem(title: "", action: #selector(toggle), keyEquivalent: "")
    let autoItem = NSMenuItem(title: "Auto (Follow Screen Brightness)", action: #selector(useAppleCurve), keyEquivalent: "")
    let effectsItem = NSMenuItem(title: "Logo Effect", action: nil, keyEquivalent: "")
    let keyEffectsItem = NSMenuItem(title: "Keyboard Effect", action: nil, keyEquivalent: "")
    let loginItem = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
    let updateItem = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
    let pageItem = NSMenuItem(title: "F7 / F9 Go Back / Forward in Safari", action: #selector(togglePageKeys), keyEquivalent: "")
    let everyAppItem = NSMenuItem(title: "Use F7 / F9 in Every App…", action: #selector(askEveryApp), keyEquivalent: "")
    var pageHotKeys: [EventHotKeyRef] = []
    var ignorePressesUntil = Date.distantPast

    var timer: Timer?
    var effectStart = Date()
    var lastSent = -1.0
    var activity: NSObjectProtocol?
    var logoRunning: Bool { timer != nil && effect != .steady }
    var keysRunning: Bool { timer != nil && keyEffect != .steady }

    var effect: Effect {
        get { Effect(rawValue: UserDefaults.standard.string(forKey: "effect") ?? "") ?? .steady }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "effect") }
    }

    // Effects swing between off and this many percent. The slider sets it while an effect runs.
    var peak: Double {
        get { UserDefaults.standard.object(forKey: "peak") as? Double ?? 100 }
        set { UserDefaults.standard.set(newValue, forKey: "peak") }
    }

    var keyEffect: KeyEffect {
        get { KeyEffect(rawValue: UserDefaults.standard.string(forKey: "keyEffect") ?? "") ?? .steady }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "keyEffect") }
    }

    // Same idea for the keyboard, 0...1.
    var keyPeak: Double {
        get { UserDefaults.standard.object(forKey: "keyPeak") as? Double ?? 1 }
        set { UserDefaults.standard.set(newValue, forKey: "keyPeak") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        effectsItem.submenu = NSMenu()
        for effect in Effect.allCases {
            let item = NSMenuItem(title: effect.title, action: #selector(chooseEffect(_:)), keyEquivalent: "")
            item.representedObject = effect.rawValue
            effectsItem.submenu?.addItem(item)
        }
        keyEffectsItem.submenu = NSMenu()
        for effect in KeyEffect.allCases {
            let item = NSMenuItem(title: effect.title, action: #selector(chooseKeyEffect(_:)), keyEquivalent: "")
            item.representedObject = effect.rawValue
            keyEffectsItem.submenu?.addItem(item)
        }

        let menu = NSMenu()
        menu.delegate = self
        menu.items = [statusLine, sliderItem(slider, label: "Logo brightness"), .separator(),
                      toggleItem, autoItem, effectsItem, .separator(),
                      NSMenuItem(title: "Keyboard Backlight", action: nil, keyEquivalent: ""),
                      sliderItem(keyboardSlider, label: "Keyboard brightness"), keyEffectsItem, .separator(),
                      NSMenuItem(title: "Float Safari Video", action: #selector(floatVideo), keyEquivalent: ""), pageItem, everyAppItem, .separator(),
                      loginItem, updateItem, .separator(),
                      NSMenuItem(title: "Quit LogoSwitch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")]
        statusItem.menu = menu
        var hotKeyPressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                    MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  id.signature == pageKeySignature, pageKeys.indices.contains(Int(id.id)) else { return OSStatus(eventNotHandledErr) }
            delegate.turnPage(Int(id.id))
            return noErr
        }, 1, &hotKeyPressed, nil, nil)
        // While the option is off, the system's key remaps are not touched at all.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { _ in if self.pageKeysOn { self.applyPageKeys() } }
        if pageKeysOn { applyPageKeys() }
        if effect == .sound { startMic() }
        syncTimer()
        refresh()
        fetchLatestVersion { latest in  // quiet check at launch: only the menu item changes
            if let latest, isNewer(latest) { self.updateItem.title = "Install Update \(latest)…" }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {  // leave steady lights behind, not ones frozen mid-swing
        if logoRunning { logo.level = nits(percent: peak) }
        if keysRunning { keyboard.brightness = Float(keyPeak) }
        if pageKeysOn { remapPageKeys(false) }  // without the app, F18 and F19 would do nothing
    }

    func sliderItem(_ slider: NSSlider, label: String) -> NSMenuItem {
        slider.target = self
        slider.frame = NSRect(x: 16, y: 4, width: 200, height: 24)
        slider.setAccessibilityLabel(label)
        let item = NSMenuItem()
        item.view = NSView(frame: NSRect(x: 0, y: 0, width: 232, height: 32))
        item.view?.addSubview(slider)
        return item
    }

    // shortcut: the timer also runs while the menu is open, doing nothing. It did not cure the dead menu by itself
    // (MenuSlider did), but the only build confirmed with a real mouse had both, so it stays until one without it
    // has been confirmed too.
    var menuOpen = false
    func menuWillOpen(_ menu: NSMenu) {
        menuOpen = true
        syncTimer()
        refresh()  // pick up changes made elsewhere (Terminal, other apps, keys)
    }
    func menuDidClose(_ menu: NSMenu) {
        menuOpen = false
        syncTimer()
    }

    // Shows what the system reports, not what this app last asked for. While an effect runs the live level is
    // somewhere mid-swing, so the effect's peak is shown instead.
    func refresh(keepSlider: Bool = false) {
        let systemOff = logo.systemOff
        let level = logoRunning ? nits(percent: peak) : logo.level
        let lit = !systemOff && level != 0
        let shown = level.map(percent(nits:)) ?? 100
        let status = !lit ? "Logo Light: Off"
            : logoRunning ? "\(effect.title) · peak \(Int(shown.rounded()))%"
            : level == nil ? "Logo Light: Auto" : "Logo Light: \(Int(shown.rounded()))%"
        statusLine.title = status
        // Mid-drag the knob belongs to the mouse: writing the system's value back would yank it whenever
        // anything else (another logo app, a second copy, Terminal) sets the light at the same moment.
        if !keepSlider { slider.doubleValue = shown }
        slider.isEnabled = !systemOff && logo.available
        toggleItem.title = lit ? "Turn Logo Light Off" : systemOff ? "Turn Logo Light On (asks for password)" : "Turn Logo Light On"
        autoItem.state = lit && level == nil ? .on : .off
        for item in effectsItem.submenu?.items ?? [] {
            item.state = item.representedObject as? String == (logoRunning ? effect : .steady).rawValue ? .on : .off
        }
        for item in keyEffectsItem.submenu?.items ?? [] {
            item.state = item.representedObject as? String == (keysRunning ? keyEffect : .steady).rawValue ? .on : .off
        }
        let keys = keyboard.brightness
        keyboardSlider.isEnabled = keys != nil
        if let keys { keyboardSlider.floatValue = keysRunning ? Float(keyPeak) : keys }
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        pageItem.state = pageKeysOn ? .on : .off
        pageItem.title = AXIsProcessTrusted() ? "F7 / F9 Go Back / Forward" : "F7 / F9 Go Back / Forward in Safari"  // which of the two is in force
        everyAppItem.isHidden = !pageKeysOn || AXIsProcessTrusted()  // the way from Safari only to every app
        statusItem.button?.toolTip = status
        statusItem.button?.image = statusIcon(lit: lit, percent: shown, description: status)
    }

    // MARK: Effects

    // One timer drives both lights. It runs while some effect is on or the menu is open.
    func syncTimer() {
        if effect != .sound { mic.stop() }
        lastSent = -1
        let needed = menuOpen || effect != .steady || keyEffect != .steady
        if needed, timer == nil {
            // App Nap would stretch the rhythm of an app that has no window.
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "light effect or open menu")
            effectStart = Date()
            let timer = Timer(timeInterval: 0.05, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
            RunLoop.main.add(timer, forMode: .common)  // keeps the rhythm while the menu is open
            self.timer = timer
        } else if !needed, let old = timer {
            old.invalidate()
            timer = nil
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
        }
    }

    @objc func tick() {
        let t = Date().timeIntervalSince(effectStart)
        if effect != .steady {
            let now = nits(percent: peak * effect.value(at: t, sound: mic.level))
            if now != lastSent {  // blink and SOS hold a level for many ticks; skip the repeat writes
                logo.level = now
                lastSent = now
            }
        }
        if keyEffect != .steady {
            for zone in 0..<keyboard.zones { keyboard.set(Float(keyPeak * keyEffect.value(at: t, zone: zone)), zone: zone) }
        }
    }

    func startMic() {
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            DispatchQueue.main.async {
                if granted {
                    self.mic.start()
                } else {
                    self.effect = .steady
                    self.logo.level = nits(percent: self.peak)
                    self.syncTimer()
                    let alert = NSAlert()
                    alert.messageText = "LogoSwitch can't use the microphone"
                    alert.informativeText = "Allow it in System Settings > Privacy & Security > Microphone."
                    NSApp.activate(ignoringOtherApps: true)
                    alert.runModal()
                }
                self.refresh()
            }
        }
    }

    @objc func chooseEffect(_ sender: NSMenuItem) {
        if !logoRunning, let current = logo.level, current > 0 { peak = percent(nits: current) }  // swing up to where the slider was
        effect = Effect(rawValue: sender.representedObject as? String ?? "") ?? .steady
        if effect == .steady { logo.level = nits(percent: peak) }
        if effect == .sound { startMic() }
        syncTimer()
        refresh()
    }

    @objc func chooseKeyEffect(_ sender: NSMenuItem) {
        if !keysRunning, let current = keyboard.brightness { keyPeak = current > 0 ? Double(current) : 1 }
        keyEffect = KeyEffect(rawValue: sender.representedObject as? String ?? "") ?? .steady
        if keyEffect == .steady { keyboard.brightness = Float(keyPeak) }
        syncTimer()
        refresh()
    }

    // MARK: Menu actions

    @objc func sliderMoved() {
        if logoRunning { peak = max(slider.doubleValue, 1) } else { logo.level = nits(percent: slider.doubleValue) }
        refresh(keepSlider: true)
    }

    @objc func keyboardMoved() {
        if keysRunning { keyPeak = Double(keyboardSlider.floatValue) } else { keyboard.brightness = keyboardSlider.floatValue }
    }

    @objc func toggle() {
        if logoRunning {  // "off" also ends the effect, and "on" later returns to its peak
            effect = .steady
            syncTimer()
            logo.level = nits(percent: peak)
        }
        if logo.systemOff {
            NSApp.activate(ignoringOtherApps: true)  // otherwise the password dialog opens behind other windows
            NSAppleScript(source: "do shell script \"\(systemOnCommand)\" with administrator privileges")?
                .executeAndReturnError(nil)
            if logo.level == 0 { logo.toggle() }  // or it would stay dark after the password
        } else {
            logo.toggle()
        }
        refresh()
    }

    @objc func useAppleCurve() {
        effect = .steady
        syncTimer()
        logo.level = nil
        refresh()
    }

    @objc func checkForUpdates() {
        fetchLatestVersion { latest in
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            guard let latest else {
                alert.messageText = "Couldn't check for updates"
                alert.informativeText = "GitHub could not be reached. Try again later."
                alert.runModal()
                return
            }
            guard isNewer(latest) else {
                alert.messageText = "LogoSwitch \(currentVersion) is up to date"
                alert.runModal()
                return
            }
            alert.messageText = "LogoSwitch \(latest) is available"
            alert.informativeText = "You have \(currentVersion). Installing downloads the new version from GitHub and restarts LogoSwitch."
            alert.addButton(withTitle: "Install")
            alert.addButton(withTitle: "Later")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            let installer = Process()
            installer.executableURL = URL(fileURLWithPath: "/bin/sh")
            installer.arguments = ["-c", installCommand]
            do { try installer.run() } catch { NSAlert(error: error).runModal() }
        }
    }

    // Safari's own Picture in Picture for the video in its front tab: a floating window with only the video,
    // which keeps playing when Safari is covered. Again puts the video back in the page.
    // Needs Safari's "Allow JavaScript from Apple Events" and the user's OK to control Safari.
    // shortcut: Safari only, and only a <video> of the page itself (not one inside a frame from another site).
    // No double quotes or backslashes in javaScript. 120 seconds is AppleScript's own patience.
    func askSafari(_ javaScript: String, patience seconds: Int = 120) -> (String?, NSDictionary?) {
        var error: NSDictionary?
        let result = NSAppleScript(source: "with timeout of \(seconds) seconds\ntell application \"Safari\" to do JavaScript \"\(javaScript)\" in front document\nend timeout")?
            .executeAndReturnError(&error)
        return (result?.stringValue, error)
    }

    @objc func floatVideo() {
        func tell(_ message: String, _ detail: String) {
            UserDefaults.standard.set(message, forKey: "lastFloat")  // the only trace of what Safari said: `defaults read` shows it
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = message
            alert.informativeText = detail
            alert.runModal()
        }
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").isEmpty else {
            return tell("Safari is not open", "Open the video in Safari, then try again.")
        }
        // The largest video on the page is the one being watched; the rest are previews and ads.
        let pick = "var v=Array.from(document.querySelectorAll('video')).sort(function(a,b){return b.clientWidth*b.clientHeight-a.clientWidth*a.clientHeight})[0];"
        let (answer, error) = askSafari("(function(){\(pick)if(!v)return 'none';var to=v.webkitPresentationMode==='picture-in-picture'?'inline':'picture-in-picture';v.webkitSetPresentationMode(to);return to})()")
        if let error {
            let message = error[NSAppleScript.errorMessage] as? String ?? "Safari did not answer"
            return tell(message, error[NSAppleScript.errorNumber] as? Int == -1743
                ? "Allow LogoSwitch to control Safari in System Settings → Privacy & Security → Automation."
                : message.contains("Allow JavaScript")
                ? "In Safari's Settings window, open the Developer tab (behind the » button if the window is narrow) and tick Allow JavaScript from Apple Events. Safari asks for your password."
                : "Open the video in a Safari window, then try again.")
        }
        if answer == "none" { return tell("No video found in Safari's front tab", "Bring the tab with the video to the front of Safari's front window.") }
        guard answer == "picture-in-picture" else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {  // Safari ignores the request without saying so when it does not trust it
            let (mode, _) = self.askSafari("(function(){\(pick)return v?v.webkitPresentationMode:'none'})()")
            if mode == "inline" { tell("Safari did not float the video", "Use Safari's own control: right-click the speaker icon in the address bar and choose Enter Picture in Picture.") }
            else { UserDefaults.standard.set(mode ?? "no answer", forKey: "lastFloat") }
        }
    }

    var pageKeysOn: Bool {
        get { UserDefaults.standard.bool(forKey: "pageKeys") }
        set { UserDefaults.standard.set(newValue, forKey: "pageKeys") }
    }
    var safariInFront: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.Safari" }

    @objc func togglePageKeys() {
        pageKeysOn.toggle()
        // The system's own dialog offers Accessibility, for every app instead of Safari only. Deny keeps Safari only.
        if pageKeysOn { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) }
        applyPageKeys()
        refresh()
    }

    // Every app (Finder, Chrome, ...) needs Accessibility, and only the user can switch that on. macOS's dialog
    // puts LogoSwitch in the list; the pane is opened too because the dialog is not shown a second time when an
    // entry of an older copy is still there. The next switch of app picks the permission up (applyPageKeys).
    @objc func askEveryApp() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    // Without Accessibility the keys are only remapped while Safari is in front, so they still change track
    // everywhere else. Runs on every switch of app while the option is on, and each time puts the keyboards and
    // the hot keys in the state they should be in, whatever they were.
    func applyPageKeys() {
        let wanted = pageKeysOn && (AXIsProcessTrusted() || safariInFront)
        remapPageKeys(wanted)
        if !wanted {
            pageHotKeys.forEach { UnregisterEventHotKey($0) }
            pageHotKeys = []
        } else if pageHotKeys.isEmpty {
            for (n, key) in pageKeys.enumerated() {
                var hotKey: EventHotKeyRef?
                RegisterEventHotKey(UInt32(key.keyCode), 0, EventHotKeyID(signature: pageKeySignature, id: UInt32(n)),
                                    GetApplicationEventTarget(), 0, &hotKey)
                if let hotKey { pageHotKeys.append(hotKey) }
            }
        }
    }

    // Same as Safari's own back and forward buttons, for the front tab. A beep is the only sign that nothing
    // happened; `defaults read` shows why.
    // shortcut: without Accessibility, a page that runs no script (the Start Page, a PDF) cannot be left this way.
    // shortcut: a layout with no Command-[ key gets Safari only even with Accessibility; its apps use another
    // shortcut for Back, which would have to be read from each app's menu.
    func turnPage(_ key: Int) {
        guard Date() > ignorePressesUntil else { return }
        if AXIsProcessTrusted() {  // any app, and Safari pages that run no script too
            if let bracket = commandKey(typing: pageKeys[key].bracket, in: TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()) {
                for down in [true, false] {
                    let press = CGEvent(keyboardEventSource: nil, virtualKey: bracket, keyDown: down)
                    press?.flags = .maskCommand
                    press?.post(tap: .cghidEventTap)
                }
                return UserDefaults.standard.set("typed Command-\(pageKeys[key].bracket)", forKey: "lastPage")
            }
            UserDefaults.standard.set("this keyboard layout has no Command-\(pageKeys[key].bracket) key", forKey: "lastPage")
        }
        guard safariInFront else { return NSSound.beep() }
        // Safari is given 2 seconds: this runs on the main thread, and a busy Safari must not freeze the menu
        // and the light effects. Presses that queued up behind a slow answer are dropped, not answered one by one.
        let asked = Date()
        let (_, error) = askSafari("history.\(pageKeys[key].go)()", patience: 2)
        if Date().timeIntervalSince(asked) > 1 { ignorePressesUntil = Date() + 0.3 }
        UserDefaults.standard.set(error?[NSAppleScript.errorMessage] as? String ?? pageKeys[key].go, forKey: "lastPage")
        if error != nil { NSSound.beep() }
    }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { NSAlert(error: error).runModal() }
        refresh()
    }
}

let delegate = App()
NSApplication.shared.delegate = delegate
NSApp.setActivationPolicy(.accessory)  // menu bar only, no Dock icon
NSApp.run()
