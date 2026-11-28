import AppKit

struct MonitorTarget: Equatable {
    let deviceName: String
    let label: String
    let bounds: CGRect
    let workingArea: CGRect
    let isPrimary: Bool
    let screen: NSScreen
}

enum MonitorService {
    static func getMonitors() -> [MonitorTarget] {
        let screens = NSScreen.screens
        let primaryScreen = screens.first
        return screens.enumerated().map { idx, screen in
            let num = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.intValue ?? (idx + 1)
            let deviceName = "display_\(num)"
            let isPrimary = (screen == primaryScreen)
            let pxW = Int(round(screen.frame.width * screen.backingScaleFactor))
            let pxH = Int(round(screen.frame.height * screen.backingScaleFactor))
            let label = buildLabel(index: idx, isPrimary: isPrimary, width: pxW, height: pxH)
            return MonitorTarget(
                deviceName: deviceName,
                label: label,
                bounds: screen.frame,
                workingArea: screen.visibleFrame,
                isPrimary: isPrimary,
                screen: screen
            )
        }
    }

    static func buildLabel(index: Int, isPrimary: Bool, width: Int, height: Int) -> String {
        let number = "\(index + 1)"
        let vertical = height > width
        let kind = isPrimary ? (vertical ? "Primary, Vertical" : "Primary") : (vertical ? "Vertical" : "Landscape")
        return "Display \(number) — \(kind) (\(width)×\(height))"
    }

    static func resolve(_ monitors: [MonitorTarget], preferredDevice: String?) -> MonitorTarget? {
        if let preferredDevice,
           let match = monitors.first(where: { $0.deviceName == preferredDevice }) {
            return match
        }
        return monitors.first(where: { $0.isPrimary }) ?? monitors.first
    }

    static func fromPoint(_ monitors: [MonitorTarget], x: CGFloat, y: CGFloat) -> MonitorTarget? {
        monitors.first(where: { $0.bounds.contains(CGPoint(x: x, y: y)) })
    }

    static func choosePlacement(_ monitors: [MonitorTarget], preferredDevice: String?, saved: CGRect?) -> CGRect {
        guard let target = resolve(monitors, preferredDevice: preferredDevice) else {
            return saved ?? CGRect(x: 100, y: 100, width: 1280, height: 800)
        }

        let hasPreference = preferredDevice != nil
        if let s = saved, s.width >= 200, s.height >= 200 {
            if let centre = fromPoint(monitors, x: s.midX, y: s.midY),
               !hasPreference || centre.deviceName == target.deviceName {
                return s
            }
        }

        let work = target.workingArea
        let width = min(saved?.width ?? floor(work.width * 0.72), work.width)
        let height = min(saved?.height ?? floor(work.height * 0.76), work.height)
        return CGRect(
            x: work.minX + floor((work.width - width) * 0.5),
            y: work.minY + floor((work.height - height) * 0.5),
            width: width,
            height: height
        )
    }
}
