import Foundation
import SwiftUI
import UIKit
import UserNotifications

enum ConnectionMode: String, CaseIterable, Identifiable {
    case auto = "auto"
    case tailscale = "tailscale"
    case lan = "lan"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "Auto"
        case .tailscale: return "Tailscale"
        case .lan: return "WLAN (LAN)"
        }
    }
}

struct JITAppEntry: Codable, Identifiable {
    let name: String
    let bundle: String
    let pid: Int
    var id: String { bundle }
}

enum Haptics {
    static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func medium() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func heavy() { UIImpactFeedbackGenerator(style: .heavy).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}

@MainActor
final class HubClient: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    private static let lastNotifTimestampKey = "hub_last_notif_timestamp_v2"
    private static let processedNotifIdsKey = "hub_processed_notif_ids_v2"
    private static let seenDealIdsKey = "hub_seen_deal_ids_v2"
    private static let piLanMigrationKey = "hub_pi_lan_migrated_90"

    @AppStorage("pi_tailscale_ip") var piTailscaleIP: String = "100.100.2.103"
    @AppStorage("pi_lan_ip") var piLanIP: String = "192.168.0.90"
    @AppStorage("pc_tailscale_ip") var pcTailscaleIP: String = "100.77.172.23"
    @AppStorage("pc_lan_ip") var pcLanIP: String = "192.168.0.33"
    @AppStorage("connection_mode") var connectionModeRaw: String = ConnectionMode.auto.rawValue

    var connectionMode: ConnectionMode {
        get { ConnectionMode(rawValue: connectionModeRaw) ?? .auto }
        set {
            connectionModeRaw = newValue.rawValue
            objectWillChange.send()
            Task { await resolveActiveHost() }
        }
    }

    @Published var activePiHost: String = "100.100.2.103"
    @Published var activeRouteLabel: String = "Tailscale"
    @Published var isConnected: Bool = false

    // JellyControl state
    @Published var jellyStatus: JellyStatusResponse?
    @Published var jellyError: String?

    // Smart Home state (HomeKit / HA / WiZ / TECHO5)
    @Published var smartHomeState: SmartHomeStateResponse?
    private var didRequestNotifAuth: Bool = false

    // Central Native Notification System (single source of truth via Pi /api/notifications)
    private var lastNotifTimestamp: Double = Date().timeIntervalSince1970
    private var notificationPollingTask: Task<Void, Never>?
    private var isPollingNotifications: Bool = false
    private var processedNotifIds: [String] = []
    private var processedNotifSet: Set<String> = []
    private var recentContentSignatures: [String: Date] = [:]
    private var seenDealIds: Set<String> = []

    // Deal Radar state
    @Published var dealState: DealStateResponse?
    @Published var deals: [DealItem] = []
    @Published var dealConfig: DealConfig?
    @Published var dealLogs: [ScanLogEntry] = []
    @Published var dealError: String?

    // SideStore, LiveContainer & SideJITServer state
    @Published var anisetteOnline: Bool = false
    @Published var sideJITOnline: Bool = false
    @Published var sideJITVersion: String = ""
    @Published var sideJITApps: [JITAppEntry] = []
    @Published var isRefreshingJIT: Bool = false
    @Published var iosStatus: IOSStatusResponse?
    @Published var isLoadingIOSStatus: Bool = false

    // Toast
    @Published var toastMessage: String?

    let deviceUDID: String = "00008150-0011515234DA401C"
    let githubLatestIPAURL: String = "https://github.com/Zerotix99/HomeHub/releases/latest/download/HomeHub.ipa"

    var appVersionString: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "3.6.0"
        return short
    }

    var appBuildString: String {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "10"
        return build
    }

    func ensureNotificationAuth() {
        guard !didRequestNotifAuth else { return }
        didRequestNotifAuth = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    override init() {
        super.init()
        let defaults = UserDefaults.standard

        // Migrate outdated Pi LAN IP (192.168.0.87 -> 192.168.0.90) once
        if !defaults.bool(forKey: Self.piLanMigrationKey) {
            if piLanIP == "192.168.0.87" || piLanIP.isEmpty {
                piLanIP = "192.168.0.90"
            }
            defaults.set(true, forKey: Self.piLanMigrationKey)
        }

        // Restore persisted notification watermark & dedupe IDs so relaunches never replay old events
        let savedTs = defaults.double(forKey: Self.lastNotifTimestampKey)
        let nowTs = Date().timeIntervalSince1970
        if savedTs > 0 && (nowTs - savedTs) < 86_400 {
            lastNotifTimestamp = savedTs
        } else {
            lastNotifTimestamp = nowTs
            defaults.set(nowTs, forKey: Self.lastNotifTimestampKey)
        }

        if let savedIds = defaults.stringArray(forKey: Self.processedNotifIdsKey) {
            processedNotifIds = Array(savedIds.suffix(150))
            processedNotifSet = Set(processedNotifIds)
        }

        if let savedDeals = defaults.stringArray(forKey: Self.seenDealIdsKey) {
            seenDealIds = Set(savedDeals)
        }

        UNUserNotificationCenter.current().delegate = self
        ensureNotificationAuth()
        startNotificationPolling()
    }

    private func persistNotificationState() {
        let defaults = UserDefaults.standard
        defaults.set(lastNotifTimestamp, forKey: Self.lastNotifTimestampKey)
        if processedNotifIds.count > 150 {
            let trimmed = Array(processedNotifIds.suffix(150))
            processedNotifIds = trimmed
            processedNotifSet = Set(trimmed)
        }
        defaults.set(processedNotifIds, forKey: Self.processedNotifIdsKey)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .badge, .list])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        completionHandler()
    }

    func startNotificationPolling() {
        notificationPollingTask?.cancel()
        notificationPollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_500_000_000)
                guard let self else { break }
                await self.pollPiNotifications()
            }
        }
    }

    func pollPiNotifications() async {
        guard !isPollingNotifications else { return }
        isPollingNotifications = true
        defer { isPollingNotifications = false }

        if !isConnected {
            await resolveActiveHost()
        }
        guard let url = URL(string: "\(jellyBaseURL)/api/notifications?since=\(String(format: "%.3f", lastNotifTimestamp))") else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 3.5
        do {
            let (data, resp) = try await session.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return }
            let res = try JSONDecoder().decode(HubNotificationsResponse.self, from: data)
            let sorted = res.notifications.sorted { $0.timestamp < $1.timestamp }
            var didAdvance = false
            for notif in sorted {
                if notif.timestamp > lastNotifTimestamp {
                    lastNotifTimestamp = notif.timestamp
                    didAdvance = true
                }
                guard !processedNotifSet.contains(notif.id) else { continue }
                processedNotifSet.insert(notif.id)
                processedNotifIds.append(notif.id)
                didAdvance = true

                // Skip stale notifications older than 120s (e.g. after long offline pause)
                let age = Date().timeIntervalSince1970 - notif.timestamp
                if age <= 120 {
                    postNativeNotification(
                        title: notif.title,
                        body: notif.body,
                        tag: notif.tag,
                        identifier: "pi-\(notif.id)"
                    )
                }
            }
            if didAdvance {
                persistNotificationState()
            }
        } catch {}
    }

    func postNativeNotification(title: String, body: String, tag: String? = nil, identifier: String? = nil) {
        ensureNotificationAuth()

        // Content/tag deduplication cooldown (prevents sensor bounce or duplicate deliveries within 6s)
        let now = Date()
        let sig = "\(tag ?? "general")|\(title.trimmingCharacters(in: .whitespacesAndNewlines))"
        if tag != "test", let lastSent = recentContentSignatures[sig], now.timeIntervalSince(lastSent) < 6.0 {
            return
        }
        recentContentSignatures[sig] = now
        if recentContentSignatures.count > 40 {
            recentContentSignatures = recentContentSignatures.filter { now.timeIntervalSince($0.value) < 60.0 }
        }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let tag {
            content.categoryIdentifier = tag
            content.threadIdentifier = "homehub-\(tag)"
        }
        let reqId = identifier ?? UUID().uuidString
        let req = UNNotificationRequest(identifier: reqId, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)

        showToast(title)
        if tag == "washer" || tag == "door" || tag == "window" {
            Haptics.warning()
        } else {
            Haptics.success()
        }
    }

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 15
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: cfg)
    }()

    var jellyBaseURL: String { "http://\(activePiHost):5050" }
    var dealBaseURL: String { "http://\(activePiHost):8888" }
    var anisetteURL: String { "http://\(activePiHost):6969" }
    var tailscaleAnisetteURL: String { "http://\(piTailscaleIP):6969" }
    var lanAnisetteURL: String { "http://\(piLanIP):6969" }
    var sideJITURL: String { "http://\(activePiHost):9191" }

    var resolvedPcHost: String {
        switch connectionMode {
        case .lan: return pcLanIP
        case .tailscale: return pcTailscaleIP
        case .auto:
            return activePiHost == piLanIP ? pcLanIP : pcTailscaleIP
        }
    }

    func showToast(_ msg: String) {
        withAnimation(.spring(response: 0.3)) {
            toastMessage = msg
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if toastMessage == msg {
                withAnimation(.easeOut(duration: 0.25)) {
                    toastMessage = nil
                }
            }
        }
    }

    func resolveActiveHost() async {
        switch connectionMode {
        case .tailscale:
            activePiHost = piTailscaleIP
            activeRouteLabel = "Tailscale"
            isConnected = await probeHost(piTailscaleIP)
            return
        case .lan:
            activePiHost = piLanIP
            activeRouteLabel = "WLAN"
            if await probeHost(piLanIP) {
                isConnected = true
            } else if await probeHost("raspberrypi4.local") {
                activePiHost = "raspberrypi4.local"
                activeRouteLabel = "WLAN (mDNS)"
                isConnected = true
            } else {
                isConnected = false
            }
            return
        case .auto:
            if await probeHost(piTailscaleIP) {
                activePiHost = piTailscaleIP
                activeRouteLabel = "Tailscale"
                isConnected = true
            } else if await probeHost(piLanIP) {
                activePiHost = piLanIP
                activeRouteLabel = "WLAN"
                isConnected = true
            } else if await probeHost("raspberrypi4.local") {
                activePiHost = "raspberrypi4.local"
                activeRouteLabel = "WLAN (mDNS)"
                isConnected = true
            } else {
                isConnected = false
            }
        }
    }

    private func probeHost(_ host: String) async -> Bool {
        guard let url = URL(string: "http://\(host):5050/api/status") else { return false }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.0
        do {
            let (_, resp) = try await session.data(for: req)
            return (resp as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    private func getJSON<T: Decodable>(_ urlString: String, timeout: TimeInterval? = nil) async throws -> T {
        guard let url = URL(string: urlString) else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        if let timeout { req.timeoutInterval = timeout }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func sendJSON<B: Encodable, R: Decodable>(_ urlString: String, method: String = "POST", body: B? = nil) async throws -> R {
        guard let url = URL(string: urlString) else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body {
            req.httpBody = try JSONEncoder().encode(body)
        }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(R.self, from: data)
    }

    // MARK: - JellyControl API

    func refreshJelly() async {
        do {
            let st: JellyStatusResponse = try await getJSON("\(jellyBaseURL)/api/status?t=\(Int(Date().timeIntervalSince1970))")
            jellyStatus = st
            jellyError = nil
            isConnected = true
        } catch {
            jellyError = "Keine Verbindung zu \(activePiHost):5050"
            if connectionMode == .auto {
                await resolveActiveHost()
            }
        }
    }

    func sendJellyAction(_ path: String, fallbackMsg: String) async {
        Haptics.medium()
        do {
            guard let url = URL(string: "\(jellyBaseURL)\(path)") else { return }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            let (data, _) = try await session.data(for: req)
            let res = try? JSONDecoder().decode(ActionResponse.self, from: data)
            Haptics.success()
            showToast(res?.message ?? fallbackMsg)
            try? await Task.sleep(nanoseconds: 800_000_000)
            async let j: () = refreshJelly()
            async let s: () = refreshSmartHome()
            _ = await (j, s)
        } catch {
            Haptics.error()
            showToast("Verbindungsfehler zum Pi")
        }
    }

    func setPcMode(serverMode: Bool) async {
        Haptics.medium()
        let endpoint = serverMode ? "/api/services/start" : "/api/services/stop"
        let fallback = serverMode ? "⚡ HomeServer-Modus aktiviert!" : "🎮 Gaming-Modus aktiviert!"
        do {
            guard let url = URL(string: "\(jellyBaseURL)\(endpoint)") else { return }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            let (data, _) = try await session.data(for: req)
            let res = try? JSONDecoder().decode(ActionResponse.self, from: data)
            Haptics.success()
            showToast(res?.message ?? fallback)
            try? await Task.sleep(nanoseconds: 800_000_000)
            async let j: () = refreshJelly()
            async let s: () = refreshSmartHome()
            _ = await (j, s)
        } catch {
            Haptics.error()
            showToast("Verbindungsfehler zum Pi")
        }
    }

    func shutdownPc() async {
        Haptics.heavy()
        await sendJellyAction("/api/shutdown", fallbackMsg: "💤 PC geht in 0W Ruhezustand…")
    }

    func wakePc() async {
        Haptics.medium()
        await sendJellyAction("/api/wake", fallbackMsg: "⚡ Wake-on-LAN gesendet!")
    }

    // MARK: - Deal Radar API

    func refreshDealState() async {
        do {
            let st: DealStateResponse = try await getJSON("\(dealBaseURL)/api/state")
            dealState = st
            dealError = nil
            isConnected = true
        } catch {
            dealError = "Deal Radar auf \(activePiHost):8888 nicht erreichbar"
        }
    }

    func fetchDeals(view: String, category: String = "all", query: String = "", sort: String = "newest") async {
        var comps = URLComponents(string: "\(dealBaseURL)/api/deals")
        comps?.queryItems = [
            URLQueryItem(name: "view", value: view),
            URLQueryItem(name: "category", value: category),
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "sort", value: sort),
            URLQueryItem(name: "limit", value: "200")
        ]
        guard let urlStr = comps?.url?.absoluteString else { return }
        do {
            let items: [DealItem] = try await getJSON(urlStr)
            deals = items
            if view == "deals" && category == "all" && query.trimmingCharacters(in: .whitespaces).isEmpty {
                notifyIfNewDeals(items)
            }
        } catch {
            dealError = "Fehler beim Laden der Deals"
        }
    }

    private func notifyIfNewDeals(_ newDeals: [DealItem]) {
        guard !seenDealIds.isEmpty else {
            for d in newDeals { seenDealIds.insert(d.id) }
            UserDefaults.standard.set(Array(seenDealIds.prefix(400)), forKey: Self.seenDealIdsKey)
            return
        }
        var didChange = false
        for d in newDeals {
            if !seenDealIds.contains(d.id) {
                seenDealIds.insert(d.id)
                didChange = true
                let score = d.dealScore ?? 0
                if score >= 60 && !d.isIgnored {
                    let loc = d.location ?? "In der Nähe"
                    postNativeNotification(
                        title: "🎯 Neuer Top-Deal: \(d.title)",
                        body: "\(d.price) • \(loc) (Score: \(score))",
                        tag: "deal",
                        identifier: "deal-\(d.id)"
                    )
                }
            }
        }
        if didChange {
            UserDefaults.standard.set(Array(seenDealIds.prefix(400)), forKey: Self.seenDealIdsKey)
        }
    }

    func updateDealState(adId: String, userState: String? = nil, notes: String? = nil) async {
        struct Payload: Encodable { let user_state: String?; let notes: String? }
        Haptics.light()
        do {
            let encoded = adId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? adId
            let _: ActionResponse = try await sendJSON(
                "\(dealBaseURL)/api/deals/\(encoded)/state",
                body: Payload(user_state: userState, notes: notes)
            )
            Haptics.success()
            await refreshDealState()
        } catch {
            Haptics.error()
            showToast("Konnte Status nicht speichern")
        }
    }

    func deleteDeal(adId: String) async {
        let encoded = adId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? adId
        guard let url = URL(string: "\(dealBaseURL)/api/deals/\(encoded)") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "DELETE"
        do {
            let _ = try await session.data(for: req)
            Haptics.success()
            showToast("🗑 Inserat entfernt")
            await refreshDealState()
        } catch {
            Haptics.error()
        }
    }

    func triggerDealScan(deep: Bool, searchName: String? = nil) async {
        struct ScanPayload: Encodable { let deep: Bool; let search_name: String?; let max_pages: Int }
        struct ScanResp: Decodable { let ok: Bool?; let triggered: Bool? }
        Haptics.medium()
        do {
            let res: ScanResp = try await sendJSON(
                "\(dealBaseURL)/api/scan",
                body: ScanPayload(deep: deep, search_name: searchName, max_pages: 25)
            )
            if res.triggered == true {
                Haptics.success()
                showToast(deep ? "🔎 Tiefenscan gestartet!" : "⚡ Schnellscan gestartet!")
            } else {
                showToast("⏳ Scan läuft bereits")
            }
            await refreshDealState()
        } catch {
            Haptics.error()
            showToast("Scan-Start fehlgeschlagen")
        }
    }

    func sendTestPush() async {
        postNativeNotification(
            title: "🔔 Native iOS Test-Mitteilung",
            body: "HomeHub empfängt alle System- & Smarthome-Benachrichtigungen direkt ohne Duplikate!",
            tag: "test"
        )
        guard let url = URL(string: "\(dealBaseURL)/api/test-ntfy") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        _ = try? await session.data(for: req)
    }

    func fetchDealConfig() async {
        do {
            dealConfig = try await getJSON("\(dealBaseURL)/api/config")
        } catch {}
    }

    func saveDealConfig(_ cfg: DealConfig) async -> Bool {
        do {
            dealConfig = try await sendJSON("\(dealBaseURL)/api/config", body: cfg)
            Haptics.success()
            return true
        } catch {
            Haptics.error()
            showToast("Speichern fehlgeschlagen")
            return false
        }
    }

    func buildKleinanzeigenURL(query: String, minPrice: Int, maxPrice: Int, radiusKm: Int, category: String) async -> String? {
        struct Req: Encodable { let query: String; let min_price: Int; let max_price: Int; let radius_km: Int; let category: String }
        struct Res: Decodable { let url: String }
        do {
            let res: Res = try await sendJSON(
                "\(dealBaseURL)/api/build-url",
                body: Req(query: query, min_price: minPrice, max_price: maxPrice, radius_km: radiusKm, category: category)
            )
            return res.url
        } catch {
            return nil
        }
    }

    func updateQuickPrice(index: Int, minPrice: Double, maxPrice: Double) async -> Bool {
        struct Req: Encodable { let index: Int; let min_price: Double; let max_price: Double; let sync_url: Bool }
        do {
            dealConfig = try await sendJSON("\(dealBaseURL)/api/searches/quick-price", body: Req(index: index, min_price: minPrice, max_price: maxPrice, sync_url: true))
            Haptics.success()
            showToast("💰 Preisspanne gespeichert!")
            return true
        } catch {
            Haptics.error()
            showToast("Ungültige Preisspanne")
            return false
        }
    }

    func deleteSearchRule(index: Int, deleteAds: Bool) async -> Bool {
        guard let url = URL(string: "\(dealBaseURL)/api/searches/\(index)?delete_ads=\(deleteAds ? "1" : "0")") else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "DELETE"
        struct DelResp: Decodable { let ok: Bool; let config: DealConfig }
        do {
            let (data, resp) = try await session.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return false }
            let parsed = try JSONDecoder().decode(DelResp.self, from: data)
            dealConfig = parsed.config
            Haptics.success()
            showToast("🗑 Gerät gelöscht")
            await refreshDealState()
            return true
        } catch {
            Haptics.error()
            showToast("Löschen fehlgeschlagen")
            return false
        }
    }

    func fetchDealLogs() async {
        dealLogs = (try? await getJSON("\(dealBaseURL)/api/logs")) ?? []
    }

    // MARK: - Anisette, LiveContainer & SideJITServer API

    func checkAnisetteHealth() async {
        guard let url = URL(string: anisetteURL) else { anisetteOnline = false; return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.5
        do {
            let (_, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            anisetteOnline = (200...299).contains(code)
        } catch {
            anisetteOnline = false
        }
    }

    func fetchIOSStatus(forceRefresh: Bool = false) async {
        guard !isLoadingIOSStatus else { return }
        isLoadingIOSStatus = true
        defer { isLoadingIOSStatus = false }

        let suffix = forceRefresh ? "?refresh=1" : ""
        do {
            let status: IOSStatusResponse = try await getJSON("\(jellyBaseURL)/api/ios/status\(suffix)", timeout: 14.0)
            iosStatus = status
            if let svc = status.services {
                anisetteOnline = svc.anisetteOnline
                if let lan = svc.piLanIp, !lan.isEmpty, lan != piLanIP, piLanIP == "192.168.0.87" {
                    piLanIP = lan
                }
            }
            if forceRefresh {
                if status.deviceOnline {
                    Haptics.success()
                    showToast("✅ \(status.nativeApps.count) signierte Apps & \(status.livecontainerApps.count) LC-Apps aktualisiert")
                } else {
                    showToast("ℹ️ iPhone gerade nicht per WLAN-usbmux erreichbar")
                }
            }
        } catch {
            if forceRefresh {
                Haptics.error()
                showToast("iOS-Status konnte nicht geladen werden")
            }
        }
    }

    func checkSideJIT() async {
        struct VerResp: Decodable { let pymobiledevice3: String?; let SideJITServer: String? }
        do {
            let ver: VerResp = try await getJSON("\(sideJITURL)/ver/")
            sideJITOnline = true
            sideJITVersion = "v\(ver.SideJITServer ?? "1.4") (pymd3 \(ver.pymobiledevice3 ?? ""))"
            await loadSideJITApps(triggerRefresh: false)
        } catch {
            sideJITOnline = false
        }
    }

    func refreshSideJITDevices() async {
        isRefreshingJIT = true
        defer { isRefreshingJIT = false }
        Haptics.medium()
        await loadSideJITApps(triggerRefresh: true)
        await fetchIOSStatus(forceRefresh: true)
        if sideJITApps.isEmpty {
            showToast("🔄 Suche iPhone… Bitte Display entsperrt lassen!")
        } else {
            Haptics.success()
            showToast("✅ \(sideJITApps.count) native Apps auf deinem iPhone gefunden!")
        }
    }

    private func loadSideJITApps(triggerRefresh: Bool) async {
        if triggerRefresh, let reURL = URL(string: "\(sideJITURL)/re/") {
            var req = URLRequest(url: reURL)
            req.timeoutInterval = 18.0
            _ = try? await session.data(for: req)
        }
        guard let url = URL(string: "\(sideJITURL)/\(deviceUDID)/") else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15.0
        do {
            let (data, _) = try await session.data(for: req)
            if let list = try? JSONDecoder().decode([JITAppEntry].self, from: data) {
                sideJITApps = list
            }
        } catch {}
    }

    func enableJIT(for app: JITAppEntry) async {
        Haptics.medium()
        let encoded = app.bundle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? app.bundle
        guard let url = URL(string: "\(sideJITURL)/\(deviceUDID)/\(encoded)/") else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 18.0
        do {
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 200
            let txt = String(data: data, encoding: .utf8) ?? "JIT aktiviert!"
            if code >= 400 || txt.contains("ERROR") || txt.contains("Could not find") {
                Haptics.warning()
                showToast("🔄 Verbinde Tunnel neu… Bitte iPhone entsperrt lassen")
                await loadSideJITApps(triggerRefresh: true)
                let (data2, _) = try await session.data(for: req)
                let txt2 = String(data: data2, encoding: .utf8) ?? "JIT aktiviert!"
                Haptics.success()
                showToast("⚡ \(txt2.replacingOccurrences(of: "\"", with: ""))")
            } else {
                Haptics.success()
                showToast("⚡ \(txt.replacingOccurrences(of: "\"", with: ""))")
                await loadSideJITApps(triggerRefresh: false)
            }
        } catch {
            Haptics.error()
            showToast("JIT fehlgeschlagen – iOS 27 nutzt StikDebug!")
        }
    }

    // MARK: - Smart Home API (HomeKit / HA / WiZ / TECHO5)

    func refreshSmartHome() async {
        ensureNotificationAuth()
        do {
            let st: SmartHomeStateResponse = try await getJSON("\(jellyBaseURL)/api/smarthome?t=\(Int(Date().timeIntervalSince1970))")
            // Door/Window push notifications come exclusively from Pi /api/notifications (Home Assistant)
            // so we never duplicate alerts here!
            smartHomeState = st
            isConnected = true
        } catch {}
    }

    func controlSmartLight(
        id: String,
        state: Bool,
        brightness: Int? = nil,
        tempK: Int? = nil,
        sceneId: Int? = nil,
        rgb: (Int, Int, Int)? = nil
    ) async {
        struct LightReq: Encodable {
            let id: String
            let state: Bool
            let brightness: Int?
            let temp_k: Int?
            let scene_id: Int?
            let r: Int?
            let g: Int?
            let b: Int?
        }
        Haptics.light()
        do {
            let _: ActionResponse = try await sendJSON(
                "\(jellyBaseURL)/api/smarthome/light",
                body: LightReq(
                    id: id,
                    state: state,
                    brightness: brightness,
                    temp_k: tempK,
                    scene_id: sceneId,
                    r: rgb?.0,
                    g: rgb?.1,
                    b: rgb?.2
                )
            )
            await refreshSmartHome()
        } catch {
            Haptics.error()
            showToast("Lampen-Steuerung fehlgeschlagen")
        }
    }

    func triggerSmartScene(_ sceneId: String) async {
        struct SceneReq: Encodable { let scene: String }
        Haptics.medium()
        do {
            let res: ActionResponse = try await sendJSON(
                "\(jellyBaseURL)/api/smarthome/scene",
                body: SceneReq(scene: sceneId)
            )
            Haptics.success()
            showToast(res.message ?? "✨ Szene aktiviert!")
            await refreshSmartHome()
            await refreshJelly()
        } catch {
            Haptics.error()
            showToast("Szene konnte nicht aktiviert werden")
        }
    }

    func toggleSmartPlug(_ plug: SmartPlugEnergyItem) async {
        struct PlugReq: Encodable {
            let id: String
            let ha_entity_id: String
            let state: Bool
        }
        Haptics.medium()
        do {
            let res: ActionResponse = try await sendJSON(
                "\(jellyBaseURL)/api/smarthome/plug",
                body: PlugReq(id: plug.id, ha_entity_id: plug.haEntityId, state: !plug.isOn)
            )
            Haptics.success()
            if let msg = res.message { showToast(msg) }
            await refreshSmartHome()
        } catch {
            Haptics.error()
            showToast("Steckdose konnte nicht geschaltet werden")
        }
    }

    func setCoverPosition(_ pos: Int) async {
        struct CoverReq: Encodable { let action: String; let position: Int? }
        Haptics.light()
        do {
            let res: ActionResponse = try await sendJSON(
                "\(jellyBaseURL)/api/smarthome/cover",
                body: CoverReq(action: "position", position: max(0, min(100, pos)))
            )
            Haptics.success()
            if let msg = res.message { showToast(msg) }
            await refreshSmartHome()
        } catch {
            Haptics.error()
            showToast("Rollo-Steuerung fehlgeschlagen")
        }
    }

    func triggerCoverAction(_ action: String) async {
        struct CoverReq: Encodable { let action: String; let position: Int? }
        Haptics.medium()
        do {
            let res: ActionResponse = try await sendJSON(
                "\(jellyBaseURL)/api/smarthome/cover",
                body: CoverReq(action: action, position: nil)
            )
            Haptics.success()
            if let msg = res.message { showToast(msg) }
            await refreshSmartHome()
        } catch {
            Haptics.error()
            showToast("Rollo-Befehl fehlgeschlagen")
        }
    }

    func setClimate(hvacMode: String? = nil, targetTemp: Double? = nil) async {
        struct ClimateReq: Encodable { let hvac_mode: String?; let target_temp: Double? }
        Haptics.light()
        do {
            let res: ActionResponse = try await sendJSON(
                "\(jellyBaseURL)/api/smarthome/climate",
                body: ClimateReq(hvac_mode: hvacMode, target_temp: targetTemp)
            )
            Haptics.success()
            if let msg = res.message { showToast(msg) }
            await refreshSmartHome()
        } catch {
            Haptics.error()
            showToast("Heizungs-Steuerung fehlgeschlagen")
        }
    }

    func controlMediaPlayer(id: String, haEntityId: String, action: String, volumePct: Int? = nil) async {
        struct MediaReq: Encodable { let id: String; let ha_entity_id: String; let action: String; let volume_pct: Int? }
        Haptics.light()
        do {
            let res: ActionResponse = try await sendJSON(
                "\(jellyBaseURL)/api/smarthome/media",
                body: MediaReq(id: id, ha_entity_id: haEntityId, action: action, volume_pct: volumePct)
            )
            Haptics.success()
            if let msg = res.message { showToast(msg) }
            await refreshSmartHome()
        } catch {
            Haptics.error()
            showToast("Media-Steuerung fehlgeschlagen")
        }
    }

    func toggleAutomation(id: String, enabled: Bool) async {
        struct AutoReq: Encodable { let id: String; let enabled: Bool }
        Haptics.light()
        do {
            let res: ActionResponse = try await sendJSON(
                "\(jellyBaseURL)/api/smarthome/automation",
                body: AutoReq(id: id, enabled: enabled)
            )
            Haptics.success()
            if let msg = res.message { showToast(msg) }
            await refreshSmartHome()
        } catch {
            Haptics.error()
            showToast("Automation konnte nicht umgeschaltet werden")
        }
    }
}
