import CoreGraphics
import Foundation

typealias GetDisplayList = @convention(c) (
    UInt32, UnsafeMutablePointer<CGDirectDisplayID>?, UnsafeMutablePointer<UInt32>?
) -> CGError
typealias ConfigureDisplayEnabled = @convention(c) (
    CGDisplayConfigRef?, CGDirectDisplayID, Bool
) -> CGError

enum PanelChange {
    case done
    case needsExternal
    case failed
}

// shortcut: SkyLight is private, recheck these symbols after macOS updates.
let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

func report(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

func configure(
    scope: CGConfigureOption = .forSession,
    _ updates: (CGDisplayConfigRef) -> CGError
) -> CGError {
    var configuration: CGDisplayConfigRef?
    let result = CGBeginDisplayConfiguration(&configuration)
    guard result == .success, let configuration else { return .failure }
    let update = updates(configuration)
    guard update == .success else {
        CGCancelDisplayConfiguration(configuration)
        return update
    }
    return CGCompleteDisplayConfiguration(configuration, scope)
}

func knownDisplays() -> [CGDirectDisplayID] {
    guard let skyLight, let list = dlsym(skyLight, "CGSGetDisplayList") else { return [] }
    let getDisplays = unsafeBitCast(list, to: GetDisplayList.self)
    var count: UInt32 = 0
    guard getDisplays(0, nil, &count) == .success, count > 0 else { return [] }
    var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
    guard getDisplays(count, &ids, &count) == .success else { return [] }
    return Array(ids.prefix(Int(count)))
}

func setPanel(_ requested: Bool? = nil, virtualDisplay: CGDirectDisplayID? = nil) -> PanelChange {
    guard let skyLight, let enable = dlsym(skyLight, "CGSConfigureDisplayEnabled") else {
        report("Cette version de macOS ne permet pas de déconnecter la dalle par cette commande.")
        return .failed
    }
    let setEnabled = unsafeBitCast(enable, to: ConfigureDisplayEnabled.self)
    let displays = knownDisplays()
    guard let panel = displays.first(where: { CGDisplayIsBuiltin($0) != 0 }) else {
        report("Dalle intégrée introuvable.")
        return .failed
    }

    let online = CGDisplayIsOnline(panel) != 0
    let turnOn = requested ?? !online
    guard turnOn != online else { return .done }

    if !turnOn {
        let external = displays.filter { id in
            guard CGDisplayIsBuiltin(id) == 0, CGDisplayIsOnline(id) != 0 else { return false }
            if let virtualDisplay { return id == virtualDisplay }
            return !isToggleVirtualDisplay(id)
        }
        guard external.contains(where: {
            CGDisplayIsActive($0) != 0 || CGDisplayMirrorsDisplay($0) == panel
        }) else {
            return .needsExternal
        }

        for mirror in external where CGDisplayMirrorsDisplay(mirror) == panel {
            let result = configure { CGConfigureDisplayMirrorOfDisplay($0, mirror, kCGNullDirectDisplay) }
            guard result == .success else {
                report("Impossible de désactiver la recopie vidéo (\(result.rawValue)).")
                return .failed
            }
        }
        guard external.contains(where: { CGDisplayIsActive($0) != 0 }) else {
            report("L’écran de remplacement n’est pas devenu actif. La dalle reste allumée.")
            return .failed
        }
    }

    let scope: CGConfigureOption = virtualDisplay == nil ? .forSession : .forAppOnly
    let result = configure(scope: scope) { setEnabled($0, panel, turnOn) }
    guard result == .success else {
        report("Impossible de basculer la dalle (\(result.rawValue)).")
        return .failed
    }
    return .done
}

func waitForDisplay(_ condition: () -> Bool) -> Bool {
    let deadline = ProcessInfo.processInfo.systemUptime + 4
    while !condition() {
        guard ProcessInfo.processInfo.systemUptime < deadline else { return false }
        Thread.sleep(forTimeInterval: 0.05)
    }
    return true
}

func runVirtualSession() -> Int32 {
    guard let panel = knownDisplays().first(where: { CGDisplayIsBuiltin($0) != 0 }),
          CGDisplayIsOnline(panel) != 0 else {
        report("La dalle doit être allumée avant de passer à l’écran virtuel.")
        return 1
    }

    var virtualID: CGDirectDisplayID = 0
    guard let display = createVirtualDisplay(&virtualID) else {
        report("Impossible de créer l’écran virtuel.")
        return 1
    }
    defer { withExtendedLifetime(display) {} }
    guard waitForDisplay({ CGDisplayIsActive(virtualID) != 0 }) else {
        report("L’écran virtuel n’est pas devenu actif. La dalle reste allumée.")
        return 1
    }

    var input = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
    guard poll(&input, 1, 0) == 0 else { return 0 }
    guard setPanel(false, virtualDisplay: virtualID) == .done else { return 1 }
    guard waitForDisplay({ CGDisplayIsOnline(panel) == 0 }) else {
        _ = setPanel(true)
        report("macOS n’a pas éteint la dalle en mode virtuel.")
        return 1
    }

    // Keep the virtual desktop alive until macOS brings the physical panel back.
    while CGDisplayIsOnline(panel) == 0, CGDisplayIsActive(virtualID) != 0,
          poll(&input, 1, 250) == 0 {}
    while CGDisplayIsOnline(panel) == 0 {
        _ = setPanel(true)
        Thread.sleep(forTimeInterval: 0.5)
    }
    return 0
}

@MainActor
var virtualSession: (process: Process, input: FileHandle)?

@MainActor
@discardableResult
func changePanel(_ requested: Bool? = nil) -> Bool {
    if let virtualSession, virtualSession.process.isRunning {
        if requested != false {
            try? virtualSession.input.close()
        }
        return true
    }
    virtualSession = nil
    let result = setPanel(requested)
    guard result == .needsExternal else { return result == .done }

    let process = Process()
    let input = Pipe()
    process.executableURL = Bundle.main.executableURL
    process.arguments = ["--virtual-session"]
    process.standardInput = input
    do {
        try process.run()
        virtualSession = (process, input.fileHandleForWriting)
        return true
    } catch {
        report("Impossible de démarrer le mode virtuel (\(error.localizedDescription)).")
        return false
    }
}

@main
struct DisplayToggle {
    @MainActor
    static func main() {
        let argument = CommandLine.arguments.dropFirst().first
        switch argument {
        case "--listen", nil: DisplayControls.run(showSettings: argument == nil)
        case "--virtual-session": exit(runVirtualSession())
        case "on", "builtin": exit(setPanel(true) == .done ? 0 : 1)
        case "off", "external", "toggle":
            let requested = argument == "off" || argument == "external" ? false : nil
            let result = setPanel(requested)
            if result == .needsExternal {
                report("Branchez un écran externe ou utilisez le raccourci pour le mode virtuel.")
            }
            exit(result == .done ? 0 : 1)
        default:
            report("Usage : macos-display-toggle [toggle|on|off]")
            exit(2)
        }
    }
}
