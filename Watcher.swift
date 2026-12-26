import AppKit
import CoreLocation
import CoreWLAN
import SystemConfiguration

final class Watcher: NSObject, CLLocationManagerDelegate {
    let permission = CLLocationManager()
    let services = Services()
    var store: SCDynamicStore?
    var lastMode: Bool?
    var missingSince: TimeInterval?
    var timer: Timer?
    var lastUpdate = Date.distantPast
    var previous: Live?
    var pending: DispatchWorkItem?
    var permissionOnly = false

    func start() {
        permissionOnly = CommandLine.arguments.contains("--authorize")
        permission.delegate = self
        if permissionOnly {
            if permission.authorizationStatus == .notDetermined {
                NSApp.activate(ignoringOtherApps: true)
                permission.requestWhenInUseAuthorization()
                if permission.authorizationStatus == .notDetermined { permission.requestLocation() }
            } else {
                reportPermission()
            }
            return
        }
        if permission.authorizationStatus == .notDetermined {
            permission.requestWhenInUseAuthorization()
            if permission.authorizationStatus == .notDetermined { permission.requestLocation() }
        }
        store = SCDynamicStoreCreate(nil, "UU Wi-Fi" as CFString, { _, _, _ in
            Watcher.shared.schedule()
        }, nil)
        if let store {
            let keys = ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6"]
            let patterns = ["State:/Network/Interface/[^/]+/(AirPort|Link)"]
            _ = SCDynamicStoreSetNotificationKeys(store, keys as CFArray, patterns as CFArray)
            _ = SCDynamicStoreSetDispatchQueue(store, .main)
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(schedule),
            name: Notification.Name("local.uu.networkRulesChanged"), object: nil)
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in Watcher.shared.refresh() }
        refresh()
    }

    func reportPermission() {
        let name = CWWiFiClient.shared().interface()?.ssid()
        log("授权状态 \(permission.authorizationStatus.rawValue)，可读取网络名 \(name != nil)")
        exit(0)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if permissionOnly {
            if manager.authorizationStatus != .notDetermined { reportPermission() }
        } else { schedule() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {}
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if permissionOnly && manager.authorizationStatus != .notDetermined { reportPermission() }
    }

    @objc func schedule() {
        pending?.cancel()
        let task = DispatchWorkItem { Watcher.shared.refresh() }
        pending = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: task)
    }

    func primary(_ family: String) -> String? {
        guard let store else { return nil }
        let key = "State:/Network/Global/" + family
        let value = SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any]
        return value?["PrimaryInterface"] as? String
    }

    func refresh() {
        var state = Live()
        defer {
            if previous?.name != state.name || previous?.mode != state.mode ||
                previous?.issue != state.issue || Date().timeIntervalSince(lastUpdate) >= 15 {
                do {
                    try JSONEncoder().encode(state).write(to: stateURL, options: .atomic)
                    if previous?.mode != state.mode { log("UU mode: \(state.mode)") }
                    previous = state
                    lastUpdate = Date()
                } catch { log(error.localizedDescription) }
            }
        }
        do {
            let rules = try Rules.load()
            let wifi = CWWiFiClient.shared().interface()
            let route = primary("IPv4") ?? primary("IPv6")
            let other = route != nil && route != wifi?.interfaceName
            let ssid = wifi?.wlanChannel() == nil ? nil : wifi?.ssid()
            state.name = ssid
            let denied = permission.authorizationStatus != .authorizedAlways
            if denied && rules.enabled {
                state.issue = "请允许「UU 网络监测」使用定位服务以识别 Wi-Fi。"
            }
            if !FileManager.default.fileExists(atPath: services.profile.deletingLastPathComponent().path) {
                state.issue = state.issue ?? "请先安装并打开网易 UU 远程，完成登录后点击一键修复。"
                return
            }
            let desired = !other && !denied && rules.matches(ssid ?? "")
            if lastMode == nil {
                let saved = try Data(contentsOf: folder.appendingPathComponent("campus.profile"))
                lastMode = (try? Data(contentsOf: services.profile)) == saved
            }
            if ssid == nil && !other && !denied && rules.enabled && lastMode == true {
                let now = ProcessInfo.processInfo.systemUptime
                let since = missingSince ?? now
                missingSince = since
                let left = Double(rules.grace) - (now - since)
                if left > 0 {
                    state.mode = "grace"
                    if left < 5 { DispatchQueue.main.asyncAfter(deadline: .now() + left) { self.refresh() } }
                    return
                }
            } else { missingSince = nil }
            if !FileManager.default.fileExists(atPath: services.profile.path) {
                try services.initializeProfile(desired ? .campus : .direct)
            }
            try services.apply(optimized: desired, warp: rules.warp)
            lastMode = desired
            state.mode = desired ? "campus" : "direct"
        } catch {
            state.issue = String(describing: error)
            if previous?.issue != state.issue { schedule() }
        }
    }

    static let shared = Watcher()
}

@main
struct Monitor {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        DispatchQueue.main.async { Watcher.shared.start() }
        app.run()
    }
}
