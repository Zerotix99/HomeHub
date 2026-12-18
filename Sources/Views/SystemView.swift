import SwiftUI
import LocalAuthentication

struct SystemView: View {
    @EnvironmentObject var client: HubClient
    @Environment(\.openURL) private var openURL

    @State private var showPowerCycleAlert = false
    @State private var showTerminal = false
    @State private var showDealLogs = false
    @State private var showIPEditor = false
    @State private var showAllLCApps = false

    private var jitLCApps: [LiveContainerGuestApp] {
        (client.iosStatus?.livecontainerApps ?? []).filter(\.isJitNeeded)
    }

    private var otherLCApps: [LiveContainerGuestApp] {
        (client.iosStatus?.livecontainerApps ?? []).filter { !$0.isJitNeeded }
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    PiGatewayBar()

                    appUpdateAndLiveContainerCard

                    nativeSigningStatusCard

                    liveContainerJITCard

                    sideJITServerCard

                    networkRouteCard

                    piGatewayAndAnisetteCard

                    diagnosticsAndEmergencyCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 30)
            }
            .background(HubTheme.bg.ignoresSafeArea())
            .navigationTitle("System & Tailscale JIT")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.light()
                        Task {
                            await client.resolveActiveHost()
                            await client.refreshJelly()
                            await client.checkAnisetteHealth()
                            await client.checkSideJIT()
                            await client.fetchIOSStatus(forceRefresh: true)
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise.circle.fill")
                            .font(.title3)
                            .foregroundStyle(HubTheme.sky)
                    }
                }
            }
            .refreshable {
                await client.resolveActiveHost()
                await client.refreshJelly()
                await client.checkAnisetteHealth()
                await client.checkSideJIT()
                await client.fetchIOSStatus(forceRefresh: true)
            }
            .alert("⚠️ Notfall Power-Cycle ausführen?", isPresented: $showPowerCycleAlert) {
                Button("Abbrechen", role: .cancel) {}
                Button("Strom 5s trennen & neustarten", role: .destructive) {
                    Task { await client.sendJellyAction("/api/plug/powercycle", fallbackMsg: "Power-Cycle gestartet!") }
                }
            } message: {
                if client.jellyStatus?.pcOnline == true {
                    Text("ACHTUNG: Dein PC ist gerade ONLINE! Ein Power-Cycle trennt den Strom hart (wie Stecker ziehen) und kann Datenverlust verursachen. Nur bei komplettem Freeze nutzen!")
                } else {
                    Text("Die SmartLife-Steckdose wird für 5 Sekunden getrennt und danach automatisch wieder eingeschaltet.")
                }
            }
            .sheet(isPresented: $showIPEditor) {
                ipEditorSheet
            }
            .sheet(isPresented: $showTerminal) {
                NavigationStack {
                    ScrollView {
                        Text(client.jellyStatus?.terminalText ?? "Keine Daten")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.green)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                    .background(Color.black)
                    .navigationTitle("PC Status & Power-Log")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) { Button("Fertig") { showTerminal = false } }
                    }
                }
            }
            .sheet(isPresented: $showDealLogs) {
                NavigationStack {
                    List(client.dealLogs) { entry in
                        HStack(alignment: .top, spacing: 8) {
                            Text(entry.ts).font(.caption2.monospaced()).foregroundStyle(.secondary)
                            Text(entry.msg).font(.caption.monospaced())
                        }
                    }
                    .navigationTitle("Deal Radar Live-Logs")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) { Button("Fertig") { showDealLogs = false } }
                    }
                }
            }
        }
        .task {
            async let a: () = client.checkAnisetteHealth()
            async let s: () = client.checkSideJIT()
            async let i: () = client.fetchIOSStatus(forceRefresh: false)
            _ = await (a, s, i)
        }
    }

    // MARK: - 1. App Update & LiveContainer + SideStore Card

    private var appUpdateAndLiveContainerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                IconBadge(symbol: "iphone.and.arrow.forward", colors: [HubTheme.indigo, HubTheme.purple], size: 38, iconSize: 17)
                VStack(alignment: .leading, spacing: 2) {
                    Text("LiveContainer + SideStore Update")
                        .font(.system(size: 15, weight: .heavy))
                    Text("Unterwegs per Tailscale (10.7.0.1) refreshen & updaten")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                StatusBadgePill(text: "v\(client.appVersionString)", active: true, activeColor: HubTheme.sky)
            }

            // Dynamic Changelog Box
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(HubTheme.amber)
                        .font(.caption.bold())
                    Text("Neu in Version \(client.appVersionString) (Build \(client.appBuildString)):")
                        .font(.system(size: 11.5, weight: .heavy))
                        .foregroundStyle(.white)
                }
                Text("• 🚪 Doppelte Tür-/Fenster-Benachrichtigungen behoben (Deduplizierung + Persistenz)")
                Text("• ⏱ Live 7-Tage Signing-Monitor für LiveContainer, StikDebug & HomeHub")
                Text("• ⚡ 1-Tap LiveContainer JIT-Apps (MeloNX, DolphiniOS, Manic EMU u.v.m.) + StikDebug")
                Text("• 🔊 Stabileres Hintergrund-Audio Keepalive nach Anrufen/Media-Unterbrechungen")
                Text("• 🌐 Auto-Fix Pi LAN-IP (192.168.0.90), Live-Sheets & dynamische App-Version")
            }
            .font(.system(size: 10.5))
            .foregroundStyle(.white.opacity(0.85))
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.1), lineWidth: 1))

            // Tailscale + SideStore Refresh Tip Banner
            let vpnOk = client.iosStatus?.services?.sidestoreVpnOnline ?? false
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: vpnOk ? "checkmark.shield.fill" : "antenna.radiowaves.left.and.right.circle.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(HubTheme.emerald)
                VStack(alignment: .leading, spacing: 2) {
                    Text(vpnOk ? "Tailscale SideStore-VPN (10.7.0.1) aktiv auf Pi 4" : "Per Tailscale / 5G direkt in SideStore refreshen:")
                        .font(.system(size: 11.5, weight: .heavy))
                        .foregroundStyle(.white)
                    Text("Mit aktivem Tailscale & Pi-Subnet 10.7.0.1 klappt Refresh auch unterwegs per 5G/LTE (Cellular Refresh in SideStore aktiv). On-Device Anisette auslassen.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(10)
            .background(HubTheme.emerald.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(HubTheme.emerald.opacity(0.35), lineWidth: 1))

            // Copyable SideStore Source URL
            Button {
                Haptics.light()
                let sourceURL = "http://\(client.activePiHost):5050/source.json"
                UIPasteboard.general.string = sourceURL
                client.showToast("📋 SideStore-Quelle kopiert!")
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "doc.on.doc.fill")
                        .font(.caption.bold())
                    Text("SideStore Repo kopieren (\(client.activePiHost):5050/source.json)")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(HubTheme.sky)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)

            // 1-Tap SideStore Install / Update
            Button {
                Haptics.medium()
                let encoded = client.githubLatestIPAURL.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? client.githubLatestIPAURL
                if let url = URL(string: "sidestore://install?url=\(encoded)") {
                    openURL(url)
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.app.fill")
                        .font(.title3.bold())
                    VStack(alignment: .leading, spacing: 1) {
                        Text("HomeHub via SideStore aktualisieren")
                            .font(.system(size: 13.5, weight: .heavy))
                        Text("Lädt neueste IPA von GitHub direkt in LiveContainer+SideStore")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    Spacer()
                    Image(systemName: "arrow.up.forward.app.fill")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(LinearGradient(colors: [HubTheme.indigo, HubTheme.purple], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 14))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)

            // Quick App Launchers (LiveContainer, SideStore, StikDebug, Safari IPA)
            HStack(spacing: 8) {
                quickSchemeButton(title: "LiveContainer", icon: "cube.transparent.fill", urlString: "livecontainer://", tint: HubTheme.sky)
                quickSchemeButton(title: "SideStore", icon: "arrow.triangle.2.circlepath.circle.fill", urlString: "sidestore://", tint: HubTheme.indigo)
                quickSchemeButton(title: "StikDebug", icon: "bolt.shield.fill", urlString: "stikdebug://", tint: HubTheme.amber)
            }

            Button {
                Haptics.light()
                if let url = URL(string: client.githubLatestIPAURL) {
                    openURL(url)
                }
            } label: {
                Label("HomeHub.ipa direkt in Safari herunterladen", systemImage: "safari.fill")
                    .font(.system(size: 11.5, weight: .bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(HubTheme.cardElevated, in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(HubTheme.border, lineWidth: 1))
                    .foregroundStyle(HubTheme.sky)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .hubCard(cornerRadius: 18, highlight: HubTheme.indigo)
    }

    private func quickSchemeButton(title: String, icon: String, urlString: String, tint: Color) -> some View {
        Button {
            Haptics.light()
            if let url = URL(string: urlString) {
                openURL(url)
            }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(HubTheme.cardElevated, in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(tint.opacity(0.35), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 2. Live 7-Day Signing Status Card

    private var nativeSigningStatusCard: some View {
        let ios = client.iosStatus
        let nativeApps = ios?.nativeApps ?? []

        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                IconBadge(symbol: "checkmark.seal.fill", colors: [HubTheme.emerald, HubTheme.sky], size: 38, iconSize: 17)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Signatur-Status (3 Free-Slots)")
                        .font(.system(size: 15, weight: .heavy))
                    if let ios, ios.deviceOnline {
                        Text("\(ios.deviceName ?? "iPhone") • iOS \(ios.iosVersion ?? "?") (\(ios.buildVersion ?? ""))")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Tippe zum Aktualisieren (WLAN-usbmux via Pi)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button {
                    Task { await client.fetchIOSStatus(forceRefresh: true) }
                } label: {
                    if client.isLoadingIOSStatus {
                        ProgressView().tint(HubTheme.sky).scaleEffect(0.85)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .bold))
                            .padding(7)
                            .background(HubTheme.cardElevated, in: Circle())
                            .foregroundStyle(HubTheme.sky)
                    }
                }
                .buttonStyle(.plain)
            }

            if nativeApps.isEmpty {
                Text("Noch keine Live-Signaturdaten geladen. Verbinde dich mit Heim-WLAN oder Tailscale und tippe auf Aktualisieren.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 8) {
                    ForEach(nativeApps) { app in
                        let urgent = app.isExpired || (app.daysLeft ?? 7) < 2
                        let badgeColor: Color = app.isExpired ? HubTheme.rose : (urgent ? HubTheme.amber : HubTheme.emerald)

                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 6) {
                                        Text(app.name)
                                            .font(.system(size: 13.5, weight: .heavy))
                                        Text("v\(app.version)")
                                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                            .foregroundStyle(HubTheme.sky)
                                    }
                                    Text(app.bundleId)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                StatusBadgePill(
                                    text: app.expirySummary,
                                    active: !app.isExpired,
                                    activeColor: badgeColor
                                )
                            }

                            if let warn = app.warning, !warn.isEmpty {
                                HStack(spacing: 5) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 10))
                                    Text(warn)
                                        .font(.system(size: 10.5, weight: .semibold))
                                }
                                .foregroundStyle(HubTheme.amber)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(HubTheme.amber.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                        .padding(10)
                        .background(HubTheme.bg.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(app.warning != nil ? HubTheme.amber.opacity(0.4) : HubTheme.border, lineWidth: 1))
                    }
                }
            }
        }
        .padding(14)
        .hubCard(cornerRadius: 18, highlight: nativeApps.contains(where: \.isExpired) ? HubTheme.rose : HubTheme.emerald.opacity(0.4))
    }

    // MARK: - 3. LiveContainer JIT Apps & Guest Apps Card (iOS 26+/27 StikDebug)

    private var liveContainerJITCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                IconBadge(symbol: "bolt.circle.fill", colors: [HubTheme.amber, HubTheme.pink], size: 38, iconSize: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text("LiveContainer JIT-Apps (iOS 27)")
                        .font(.system(size: 15, weight: .heavy))
                    Text("\(jitLCApps.count) JIT-Apps bereit • \(otherLCApps.count) weitere Container-Apps")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Haptics.medium()
                    if let url = URL(string: "stikdebug://") {
                        openURL(url)
                    }
                } label: {
                    Label("StikDebug", systemImage: "bolt.fill")
                        .font(.system(size: 11, weight: .heavy))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(HubTheme.amber, in: Capsule())
                        .foregroundStyle(.black)
                }
                .buttonStyle(.plain)
            }

            if !jitLCApps.isEmpty {
                VStack(spacing: 7) {
                    ForEach(jitLCApps) { app in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(app.name)
                                        .font(.system(size: 13, weight: .bold))
                                    Text("v\(app.version)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    if app.hasJitScript {
                                        Text("JS27")
                                            .font(.system(size: 8.5, weight: .heavy))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1.5)
                                            .background(HubTheme.emerald.opacity(0.2), in: Capsule())
                                            .foregroundStyle(HubTheme.emerald)
                                    }
                                }
                                Text(app.bundleId)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button {
                                launchLiveContainerApp(app)
                            } label: {
                                Label("Start", systemImage: "play.fill")
                                    .font(.system(size: 11, weight: .heavy))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(LinearGradient(colors: [HubTheme.amber, .orange], startPoint: .leading, endPoint: .trailing), in: Capsule())
                                    .foregroundStyle(.black)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(9)
                        .background(HubTheme.bg.opacity(0.6), in: RoundedRectangle(cornerRadius: 11))
                    }
                }
            } else {
                Text("Tippe oben auf Aktualisieren, um deine LiveContainer JIT-Apps (MeloNX, DolphiniOS, Manic EMU, Henge u.a.) direkt vom iPhone zu laden.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            if !otherLCApps.isEmpty {
                DisclosureGroup(isExpanded: $showAllLCApps) {
                    VStack(spacing: 6) {
                        ForEach(otherLCApps) { app in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(app.name) (v\(app.version))")
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(app.hasSignature ? "Signiert • Bereit" : "Wird beim 1. Start signiert")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(app.hasSignature ? HubTheme.emerald : .secondary)
                                }
                                Spacer()
                                Button {
                                    launchLiveContainerApp(app)
                                } label: {
                                    Image(systemName: "arrow.up.forward.app.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(HubTheme.sky)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .background(HubTheme.bg.opacity(0.45), in: RoundedRectangle(cornerRadius: 9))
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Text("Alle weiteren LiveContainer-Apps (\(otherLCApps.count))")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(HubTheme.sky)
                }
            }
        }
        .padding(14)
        .hubCard(cornerRadius: 18, highlight: HubTheme.amber.opacity(0.45))
    }

    private func launchLiveContainerApp(_ app: LiveContainerGuestApp) {
        Haptics.medium()
        var comps = URLComponents()
        comps.scheme = "livecontainer"
        comps.host = "livecontainer-launch"
        comps.queryItems = [URLQueryItem(name: "bundle-name", value: app.bundleDir)]
        if let url = comps.url {
            openURL(url)
        }
    }

    // MARK: - 4. SideJITServer Card (:9191)

    private var sideJITServerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                IconBadge(symbol: "cpu.fill", colors: [HubTheme.emerald, HubTheme.sky], size: 38, iconSize: 17)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pi 4 SideJITServer (:9191)")
                        .font(.system(size: 15, weight: .heavy))
                    Text(client.sideJITOnline ? "Aktiv • \(client.sideJITVersion)" : "Verbinde mit Port 9191…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                StatusBadgePill(text: client.sideJITOnline ? "ONLINE" : "OFFLINE", active: client.sideJITOnline)
            }

            // Copyable Server Address for SideStore Settings -> SideJITServer
            Button {
                let tsURL = "http://\(client.piTailscaleIP):9191"
                UIPasteboard.general.string = tsURL
                Haptics.success()
                client.showToast("📋 \(tsURL) kopiert!")
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("SERVER-ADRESSE (TIPPEN ZUM KOPIEREN)")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(.secondary)
                        Text("http://\(client.piTailscaleIP):9191")
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundStyle(HubTheme.sky)
                    }
                    Spacer()
                    Image(systemName: "doc.on.doc.fill")
                        .foregroundStyle(HubTheme.sky)
                }
                .padding(10)
                .background(HubTheme.bg.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(HubTheme.border, lineWidth: 1))
            }
            .buttonStyle(.plain)

            // Refresh / Mount Developer Disk Image Button
            Button {
                Task { await client.refreshSideJITDevices() }
            } label: {
                HStack(spacing: 8) {
                    if client.isRefreshingJIT {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "sparkles.tv.fill")
                    }
                    Text(client.isRefreshingJIT ? "Aktualisiere iPhone & App-Liste…" : "iPhone verbinden & Apps neu laden (/re/)")
                        .font(.system(size: 12.5, weight: .bold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(LinearGradient(colors: [HubTheme.emerald, .teal], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 12))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(client.isRefreshingJIT)

            if !client.sideJITApps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("ERKANNTE NATIVE APPS (SIDEJITSERVER):")
                        .font(.system(size: 9.5, weight: .heavy))
                        .foregroundStyle(.secondary)

                    ForEach(client.sideJITApps) { app in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(app.name)
                                    .font(.system(size: 13, weight: .bold))
                                Text(app.bundle)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                Task { await client.enableJIT(for: app) }
                            } label: {
                                Label("JIT", systemImage: "bolt.fill")
                                    .font(.system(size: 11.5, weight: .heavy))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(HubTheme.amber, in: Capsule())
                                    .foregroundStyle(.black)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(9)
                        .background(HubTheme.bg.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }

            Text("ℹ️ Hinweis für iOS 26+/27 (A19 Pro): Für Hardware-JIT in Emulatoren nutze oben StikDebug + LiveContainer. SideJITServer dient zusätzlich als Pi-Gateway & App-Scanner.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .hubCard(cornerRadius: 18, highlight: client.sideJITOnline ? HubTheme.emerald : nil)
    }

    // MARK: - 5. Tailscale & Network Route Card

    private var networkRouteCard: some View {
        let vpnOnline = client.iosStatus?.services?.sidestoreVpnOnline ?? false

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                IconBadge(symbol: "network", colors: [HubTheme.sky, HubTheme.indigo], size: 38, iconSize: 17)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tailscale & Netzwerk-Routing")
                        .font(.system(size: 15, weight: .heavy))
                    Text("Aktiv: \(client.activePiHost) (\(client.activeRouteLabel))")
                        .font(.system(size: 11.5))
                        .foregroundStyle(HubTheme.sky)
                }
                Spacer()
                Button {
                    showIPEditor = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.subheadline.bold())
                        .padding(8)
                        .background(HubTheme.cardElevated, in: Circle())
                        .foregroundStyle(HubTheme.sky)
                }
                .buttonStyle(.plain)
            }

            Picker("Route", selection: Binding(
                get: { client.connectionMode },
                set: { client.connectionMode = $0 }
            )) {
                ForEach(ConnectionMode.allCases) { m in
                    Text(m.label).tag(m)
                }
            }
            .pickerStyle(.segmented)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    GlowChip(text: "Pi: \(client.activePiHost)", dotColor: HubTheme.emerald, icon: "cpu")
                    GlowChip(text: "PC: \(client.resolvedPcHost)", dotColor: HubTheme.sky, icon: "desktopcomputer")
                    GlowChip(
                        text: vpnOnline ? "VPN 10.7.0.1 OK" : "Subnetz 10.7.0.1",
                        dotColor: vpnOnline ? HubTheme.emerald : HubTheme.purple,
                        icon: "lock.shield"
                    )
                }
            }
        }
        .padding(14)
        .hubCard(cornerRadius: 18)
    }

    // MARK: - 6. Pi 4 Telemetry & Anisette Card

    private var piGatewayAndAnisetteCard: some View {
        let pi = client.jellyStatus?.piStats
        let aniVer = client.iosStatus?.services?.anisetteVersion ?? "Anisette v3"

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                IconBadge(symbol: "server.rack", colors: [HubTheme.emerald, .teal], size: 38, iconSize: 17)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Raspberry Pi 4 & Anisette v3")
                        .font(.system(size: 15, weight: .heavy))
                    Text("24/7 HomeServer Gateway • \(aniVer)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                StatusBadgePill(text: client.anisetteOnline ? "ANISETTE OK" : "OFFLINE", active: client.anisetteOnline)
            }

            HStack(spacing: 8) {
                piStatBox(label: "CPU TEMP", val: pi?.tempC.map { String(format: "%.1f°C", $0) } ?? "--", color: HubTheme.emerald)
                piStatBox(label: "LOAD (1M)", val: pi?.load1m.map { String(format: "%.2f", $0) } ?? "--", color: HubTheme.sky)
                piStatBox(label: "RAM", val: pi?.ramPct.map { "\($0)%" } ?? "--", color: HubTheme.purple)
                piStatBox(label: "UPTIME", val: pi?.uptime ?? "--", color: HubTheme.amber)
            }

            VStack(spacing: 7) {
                anisetteCopyRow(label: "Tailscale (empfohlen)", url: client.tailscaleAnisetteURL)
                anisetteCopyRow(label: "Heim-WLAN (LAN)", url: client.lanAnisetteURL)
            }
        }
        .padding(14)
        .hubCard(cornerRadius: 18)
    }

    private func anisetteCopyRow(label: String, url: String) -> some View {
        Button {
            UIPasteboard.general.string = url
            Haptics.success()
            client.showToast("📋 Anisette-URL (\(url)) kopiert!")
        } label: {
            HStack {
                Image(systemName: "signature")
                    .foregroundStyle(HubTheme.emerald)
                VStack(alignment: .leading, spacing: 1) {
                    Text(label)
                        .font(.system(size: 9.5, weight: .heavy))
                        .foregroundStyle(.secondary)
                    Text(url)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                }
                Spacer()
                Text("Kopieren")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(HubTheme.sky)
            }
            .padding(9)
            .background(HubTheme.bg.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 7. Diagnostics & Face ID Emergency Plug

    private var diagnosticsAndEmergencyCard: some View {
        let plugOn = client.jellyStatus?.plug?.state ?? true
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                IconBadge(symbol: "wrench.and.screwdriver.fill", colors: [HubTheme.amber, HubTheme.rose], size: 38, iconSize: 17)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Diagnose & Notfall-Steuerung")
                        .font(.system(size: 15, weight: .heavy))
                    Text("Live-Logs & SmartLife 230V Hardware-Reset")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                StatusBadgePill(text: plugOn ? "230V AN" : "230V AUS", active: plugOn)
            }

            HStack(spacing: 8) {
                Button {
                    showTerminal = true
                } label: {
                    Label("PC Power-Log", systemImage: "terminal.fill")
                        .font(.system(size: 12, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(HubTheme.cardElevated, in: RoundedRectangle(cornerRadius: 11))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Button {
                    Task {
                        await client.fetchDealLogs()
                        showDealLogs = true
                    }
                } label: {
                    Label("Radar-Logs", systemImage: "doc.text.magnifyingglass")
                        .font(.system(size: 12, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(HubTheme.cardElevated, in: RoundedRectangle(cornerRadius: 11))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }

            Button {
                authenticateAndPromptPowerCycle()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "faceid")
                        .font(.subheadline.bold())
                    Text("Notfall Power-Cycle (SmartLife 5s Reset)")
                        .font(.system(size: 12.5, weight: .bold))
                    Spacer()
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(HubTheme.rose.opacity(0.16), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(HubTheme.rose.opacity(0.45), lineWidth: 1))
                .foregroundStyle(HubTheme.rose)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .hubCard(cornerRadius: 18)
    }

    private func piStatBox(label: String, val: String, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(label).font(.system(size: 8.5, weight: .heavy)).foregroundStyle(.secondary)
            Text(val).font(.system(size: 12.5, weight: .heavy)).foregroundStyle(color).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(HubTheme.bg.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
    }

    private var ipEditorSheet: some View {
        NavigationStack {
            Form {
                Section("Raspberry Pi 4 Gateway") {
                    LabeledContent("Tailscale IP") {
                        TextField("100.100.2.103", text: $client.piTailscaleIP)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.numbersAndPunctuation)
                    }
                    LabeledContent("WLAN (LAN) IP") {
                        TextField("192.168.0.90", text: $client.piLanIP)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.numbersAndPunctuation)
                    }
                }
                Section("Windows HomeServer PC") {
                    LabeledContent("Tailscale IP") {
                        TextField("100.77.172.23", text: $client.pcTailscaleIP)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.numbersAndPunctuation)
                    }
                    LabeledContent("WLAN (LAN) IP") {
                        TextField("192.168.0.33", text: $client.pcLanIP)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.numbersAndPunctuation)
                    }
                }
            }
            .navigationTitle("Host-Adressen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fertig") {
                        showIPEditor = false
                        Task { await client.resolveActiveHost() }
                    }
                }
            }
        }
    }

    private func authenticateAndPromptPowerCycle() {
        Haptics.warning()
        let context = LAContext()
        var error: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) {
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Notfall Power-Cycle für SmartLife-Steckdose freigeben") { success, _ in
                Task { @MainActor in
                    if success {
                        showPowerCycleAlert = true
                    } else {
                        client.showToast("🔒 Face ID abgebrochen")
                    }
                }
            }
        } else {
            showPowerCycleAlert = true
        }
    }
}
