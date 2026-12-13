import Foundation
import IOKit.ps
import Observation

@MainActor
@Observable
final class PowerMonitor {
    static let shared = PowerMonitor()

    private(set) var onBattery = false
    private(set) var lowPowerMode = false
    private(set) var hot = false

    var saving: Bool { onBattery || lowPowerMode || hot }

    @ObservationIgnored private var source: CFRunLoopSource?

    private init() {
        refresh()
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.refresh() }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            self.source = source
        }
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { PowerMonitor.shared.refresh() }
            }
        }
    }

    func refresh() {
        let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
        let type = info.flatMap { IOPSGetProvidingPowerSourceType($0)?.takeUnretainedValue() as String? }
        let battery = type == kIOPMBatteryPowerKey
        let low = ProcessInfo.processInfo.isLowPowerModeEnabled
        let thermal = ProcessInfo.processInfo.thermalState
        let isHot = thermal == .serious || thermal == .critical
        if battery != onBattery { onBattery = battery }
        if low != lowPowerMode { lowPowerMode = low }
        if isHot != hot { hot = isHot }
    }
}
