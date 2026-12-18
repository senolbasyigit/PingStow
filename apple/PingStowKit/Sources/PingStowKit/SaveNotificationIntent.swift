import AppIntents
import Foundation

/// Opens the archive once per process and reuses it.
public enum ArchiveStore {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var archive: Archive?
    nonisolated(unsafe) static var override: (() throws -> Archive)?
    nonisolated(unsafe) public static var settings = PingStowSettings()

    public static func shared() throws -> Archive {
        lock.lock()
        defer { lock.unlock() }
        if let archive { return archive }
        let opened = try override?() ?? Archive(path: Archive.defaultPath(), keys: KeychainMasterKeyStore())
        archive = opened
        return opened
    }

    /// Tests only: replaces the archive the intent writes to.
    public static func use(_ make: @escaping () throws -> Archive) {
        lock.lock()
        defer { lock.unlock() }
        archive = nil
        override = make
    }
}

/// Shortcuts action. A personal automation with the iOS 27 "Notification"
/// trigger passes the notification's App, Title and Body to these parameters.
public struct SaveNotificationIntent: AppIntent {
    public static var title: LocalizedStringResource = "Bildirimi Kaydet"
    public static var description = IntentDescription(
        "Gelen bildirimi PingStow arşivine bu cihazda şifreli olarak kaydeder. İnternete hiçbir şey gönderilmez.")
    public static var openAppWhenRun = false
    public static var isDiscoverable = true

    @Parameter(title: "Uygulama", default: "")
    public var app: String

    @Parameter(title: "Başlık", default: "")
    public var heading: String

    @Parameter(title: "Metin", default: "")
    public var text: String

    public init() {}

    public init(app: String, heading: String, text: String) {
        self.app = app
        self.heading = heading
        self.text = text
    }

    public static var parameterSummary: some ParameterSummary {
        Summary("\(\.$app) bildirimini kaydet") {
            \.$heading
            \.$text
        }
    }

    public func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let settings = ArchiveStore.settings
        guard settings.enabled else { return .result(value: "kayıt kapalı") }
        let result: SaveResult
        do {
            let archive = try ArchiveStore.shared()
            result = try archive.save(IncomingNotification(app: app, title: heading, body: text))
            if case .saved = result {
                settings.lastCapture = archive.now()
                try? archive.prune(days: settings.days)
            }
        } catch {
            settings.failed = true
            throw error
        }
        switch result {
        case .saved: return .result(value: "kaydedildi")
        case .duplicate: return .result(value: "zaten kayıtlı")
        case .blocked: return .result(value: "kaynak engelli")
        case .empty: return .result(value: "boş bildirim")
        }
    }
}

public struct PingStowIntents: AppIntentsPackage {}
