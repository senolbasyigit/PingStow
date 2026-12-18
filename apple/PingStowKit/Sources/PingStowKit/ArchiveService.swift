import Foundation
#if canImport(LocalAuthentication)
import LocalAuthentication
#endif

/// User choices shared by the app screen and the Shortcuts action.
public struct PingStowSettings {
    let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var enabled: Bool {
        get { defaults.bool(forKey: "enabled") }
        nonmutating set { defaults.set(newValue, forKey: "enabled") }
    }
    public var lock: Bool {
        get { defaults.bool(forKey: "lock") }
        nonmutating set { defaults.set(newValue, forKey: "lock") }
    }
    public var days: Int64 {
        get { Int64(defaults.integer(forKey: "days")) }
        nonmutating set { defaults.set(Int(newValue), forKey: "days") }
    }
    /// Time of the last notification a Shortcuts automation delivered.
    public var lastCapture: Int64 {
        get { Int64(defaults.double(forKey: "lastCapture")) }
        nonmutating set { defaults.set(Double(newValue), forKey: "lastCapture") }
    }
    public var failed: Bool {
        get { defaults.bool(forKey: "failed") }
        nonmutating set { defaults.set(newValue, forKey: "failed") }
    }
}

/// A channel error shown to the user as is.
public struct ServiceError: Error, Equatable {
    public let code: String
    public let message: String
}

/// Answers the Flutter `pingstow/archive` channel on iOS. Kept free of
/// Flutter types so it can be tested on its own.
public final class ArchiveService {
    public let settings: PingStowSettings
    let archive: () throws -> Archive
    let authenticate: (String) async -> Bool
    public private(set) var locked: Bool

    public init(settings: PingStowSettings = PingStowSettings(),
                archive: @escaping () throws -> Archive = { try ArchiveStore.shared() },
                authenticate: @escaping (String) async -> Bool = ArchiveService.deviceOwner) {
        self.settings = settings
        self.archive = archive
        self.authenticate = authenticate
        locked = settings.lock
    }

    /// Face ID, Touch ID or the phone passcode.
    public static func deviceOwner(_ reason: String) async -> Bool {
        #if canImport(LocalAuthentication)
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
        #else
        return false
        #endif
    }

    /// Called when the app leaves the screen.
    public func relock() { if settings.lock { locked = true } }

    public func status() -> [String: Any] {
        if locked { return ["locked": true] }
        return [
            "locked": false, "platform": "ios", "lock": settings.lock, "enabled": settings.enabled,
            "access": true, "connected": settings.lastCapture > 0, "lastCapture": Int(settings.lastCapture),
            "failed": settings.failed, "usage": false, "tecno": false, "foreground": false, "running": false,
            "canNotify": true, "days": Int(settings.days), "pictures": false, "transfer": false, "modules": [String](),
        ]
    }

    public func handle(_ method: String, _ raw: Any?) async throws -> Any? {
        let args = raw as? [String: Any] ?? [:]
        let value = args.flag("value")
        switch method {
        case "status": return status()
        case "unlock":
            guard await authenticate("Arşivi açmak için doğrula") else { throw ServiceError(code: "auth", message: "Doğrulama yapılamadı.") }
            locked = false
            return nil
        default: break
        }
        if locked { throw ServiceError(code: "locked", message: "Arşiv kilitli") }
        do {
            switch method {
            case "lock":
                guard await authenticate(value ? "Arşiv kilidini açmak için doğrula" : "Arşiv kilidini kapatmak için doğrula") else {
                    throw ServiceError(code: "auth", message: "Doğrulama yapılamadı.")
                }
                settings.lock = value
                return nil
            case "enable":
                settings.enabled = value
                return nil
            case "icon":
                return nil
            case "picture": return try archive().picture(args.num("id"))
            case "page": return try archive().page(args)
            case "sources": return try archive().sources()
            case "events": return try archive().events(kind: args.str("kind"), before: args.num("before", Int64.max))
            case "policy":
                try archive().setPolicy(source: args.str("source"), flag: args.str("flag"), value: value)
                return nil
            case "favorite":
                try archive().setFavorite(record: args.num("id"), value: value)
                return nil
            case "delete":
                try archive().delete(args)
                if args.str("scope") == "all" { settings.failed = false }
                return nil
            case "estimate": return try archive().estimate(days: args.num("days"))
            case "days":
                let days = args.num("days")
                guard Archive.allowedDays.contains(days) else { throw ServiceError(code: "action", message: "Geçersiz süre.") }
                try archive().prune(days: days)
                settings.days = days
                return nil
            default:
                throw ServiceError(code: "unsupported", message: "Bu işlem iOS'ta yok.")
            }
        } catch let error as ServiceError {
            throw error
        } catch {
            throw ServiceError(code: "db", message: "Arşiv işlemi başarısız. Depolama alanını kontrol et.")
        }
    }
}
