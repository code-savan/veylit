import AppKit
import Darwin

enum TrackpadFeedbackStrength: String {
    static let preferenceKey = "trackpadFeedbackStrength"

    case system, light, medium, firm

    var amplitude: Float? {
        switch self {
        case .system: nil
        case .light: 0.3
        case .medium: 0.6
        case .firm: 1
        }
    }

    static var isAvailable: Bool { BuiltInTrackpadActuator.shared != nil }
}

func haptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern = .alignment) {
    guard P.haptics else { return }
    let value = P.defaults.string(forKey: TrackpadFeedbackStrength.preferenceKey) ?? ""
    if let amplitude = TrackpadFeedbackStrength(rawValue: value)?.amplitude,
       BuiltInTrackpadActuator.shared?.tap(amplitude: amplitude) == true { return }

    NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
}

/// AppKit exposes feedback patterns but has no amplitude control. Load the
/// built-in actuator at runtime so unsupported Macs can still use AppKit.
/// Private interface reference: Mac-Trackpad-Wizard's EnhancedHapticActuator.
private final class BuiltInTrackpadActuator {
    static let shared = BuiltInTrackpadActuator()
    private typealias Device = @convention(c) () -> Unmanaged<CFTypeRef>?
    private typealias IsBuiltIn = @convention(c) (CFTypeRef) -> Bool
    private typealias GetDeviceID = @convention(c) (CFTypeRef, UnsafeMutablePointer<UInt64>) -> Int32
    private typealias Create = @convention(c) (UInt64) -> Unmanaged<CFTypeRef>?
    private typealias Open = @convention(c) (CFTypeRef, UInt32) -> Int32
    private typealias Close = @convention(c) (CFTypeRef) -> Int32
    private typealias Actuate = @convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32

    private let library: UnsafeMutableRawPointer
    private let deviceID: UInt64
    private let create: Create
    private let open: Open
    private let close: Close
    private let actuate: Actuate
    private let lock = NSLock()

    private init?() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let library = dlopen(path, RTLD_NOW | RTLD_LOCAL) else { return nil }
        var loaded = false
        defer { if !loaded { dlclose(library) } }

        func load<T>(_ name: String, as type: T.Type) -> T? {
            guard let symbol = dlsym(library, name) else { return nil }
            return unsafeBitCast(symbol, to: type)
        }

        guard let defaultDevice = load("MTDeviceCreateDefault", as: Device.self),
              let isBuiltIn = load("MTDeviceIsBuiltIn", as: IsBuiltIn.self),
              let getID = load("MTDeviceGetDeviceID", as: GetDeviceID.self),
              let create = load("MTActuatorCreateFromDeviceID", as: Create.self),
              let open = load("MTActuatorOpen", as: Open.self),
              let close = load("MTActuatorClose", as: Close.self),
              let actuate = load("MTActuatorActuate", as: Actuate.self),
              let device = defaultDevice()?.takeRetainedValue(),
              isBuiltIn(device) else { return nil }

        var id: UInt64 = 0
        guard getID(device, &id) == 0, id != 0,
              let actuator = create(id)?.takeRetainedValue(),
              open(actuator, 0) == 0 else { return nil }
        _ = close(actuator)

        self.library = library
        self.deviceID = id
        self.create = create
        self.open = open
        self.close = close
        self.actuate = actuate
        loaded = true
    }

    deinit { dlclose(library) }

    func tap(amplitude: Float) -> Bool {
        let systemFeedback = CFPreferencesCopyAppValue("ActuateDetents" as CFString,
                                                       "com.apple.AppleMultitouchTrackpad" as CFString) as? Bool
        guard systemFeedback != false else { return false }

        return lock.withLock {
            guard let actuator = create(deviceID)?.takeRetainedValue(),
                  open(actuator, 0) == 0 else { return false }
            defer { _ = close(actuator) }
            // Use one short tap waveform at each strength.
            let tapWaveform: Int32 = 5
            return actuate(actuator, tapWaveform, 0, amplitude, 1) == 0
        }
    }
}
