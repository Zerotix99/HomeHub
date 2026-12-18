import Foundation

struct IOSStatusResponse: Codable {
    let ok: Bool
    let deviceOnline: Bool
    let deviceName: String?
    let iosVersion: String?
    let buildVersion: String?
    let model: String?
    let udid: String?
    let nativeApps: [NativeSignedApp]
    let livecontainerApps: [LiveContainerGuestApp]
    let services: PiSideloadServices?
    let checkedAt: Double?
    let error: String?

    enum CodingKeys: String, CodingKey {
        case ok, model, udid, services, error
        case deviceOnline = "device_online"
        case deviceName = "device_name"
        case iosVersion = "ios_version"
        case buildVersion = "build_version"
        case nativeApps = "native_apps"
        case livecontainerApps = "livecontainer_apps"
        case checkedAt = "checked_at"
    }
}

struct NativeSignedApp: Codable, Identifiable {
    let name: String
    let bundleId: String
    let version: String
    let build: String
    let getTaskAllow: Bool
    let keychainGroupsCount: Int
    let appGroups: [String]
    let expiresIso: String?
    let daysLeft: Int?
    let hoursLeft: Int?
    let isExpired: Bool
    let warning: String?

    var id: String { bundleId }

    enum CodingKeys: String, CodingKey {
        case name, version, build, warning
        case bundleId = "bundle_id"
        case getTaskAllow = "get_task_allow"
        case keychainGroupsCount = "keychain_groups_count"
        case appGroups = "app_groups"
        case expiresIso = "expires_iso"
        case daysLeft = "days_left"
        case hoursLeft = "hours_left"
        case isExpired = "is_expired"
    }

    var expirySummary: String {
        if isExpired { return "Abgelaufen" }
        guard let d = daysLeft, let h = hoursLeft else { return "Unbekannt" }
        if d > 0 { return "\(d)T \(h)h" }
        return "\(h)h"
    }
}

struct LiveContainerGuestApp: Codable, Identifiable {
    let name: String
    let bundleDir: String
    let bundleId: String
    let version: String
    let isJitNeeded: Bool
    let hasJitScript: Bool
    let hasSignature: Bool
    let hasData: Bool
    let segMismatch: Bool

    var id: String { bundleDir }

    enum CodingKeys: String, CodingKey {
        case name, version
        case bundleDir = "bundle_dir"
        case bundleId = "bundle_id"
        case isJitNeeded = "is_jit_needed"
        case hasJitScript = "has_jit_script"
        case hasSignature = "has_signature"
        case hasData = "has_data"
        case segMismatch = "seg_mismatch"
    }
}

struct PiSideloadServices: Codable {
    let anisetteOnline: Bool
    let anisetteVersion: String?
    let sidestoreVpnOnline: Bool
    let sidestoreVpnIp: String?
    let sidejitOnline: Bool
    let piLanIp: String?
    let piTailscaleIp: String?

    enum CodingKeys: String, CodingKey {
        case anisetteOnline = "anisette_online"
        case anisetteVersion = "anisette_version"
        case sidestoreVpnOnline = "sidestore_vpn_online"
        case sidestoreVpnIp = "sidestore_vpn_ip"
        case sidejitOnline = "sidejit_online"
        case piLanIp = "pi_lan_ip"
        case piTailscaleIp = "pi_tailscale_ip"
    }
}
