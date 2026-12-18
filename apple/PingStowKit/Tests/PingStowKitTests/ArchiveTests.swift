import CryptoKit
import Foundation
import SQLite3
import XCTest
@testable import PingStowKit

final class ArchiveTests: XCTestCase {
    var folder: URL!
    var path: String { folder.appendingPathComponent("history.db").path }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func rawBlobs(_ sql: String) throws -> [Data] {
        let db = try Database(path: path)
        var out: [Data] = []
        try db.query(sql) { out.append($0.blob(0)) }
        return out
    }

    func testSavesThreeFieldsAndReadsThemBack() throws {
        let archive = try Archive(path: path, keys: EphemeralMasterKeyStore())
        XCTAssertEqual(try archive.save(IncomingNotification(app: "Banka", title: "Ödeme", body: "250,00 TL çekildi", time: 1_000)), .saved(record: 1))
        let rows = try archive.recent()
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].app, "Banka")
        XCTAssertEqual(rows[0].source, "ios:Banka")
        XCTAssertEqual(rows[0].title, "Ödeme")
        XCTAssertEqual(rows[0].body, "250,00 TL çekildi")
        XCTAssertEqual(rows[0].time, 1_000)
    }

    func testNothingIsStoredInPlainText() throws {
        let archive = try Archive(path: path, keys: EphemeralMasterKeyStore())
        _ = try archive.save(IncomingNotification(app: "GizliUygulama", title: "GizliBaslik", body: "GizliMetin", time: 5))
        let file = try Data(contentsOf: URL(fileURLWithPath: path))
        let wal = (try? Data(contentsOf: URL(fileURLWithPath: path + "-wal"))) ?? Data()
        for word in ["GizliUygulama", "GizliBaslik", "GizliMetin"] {
            XCTAssertNil(file.range(of: Data(word.utf8)), word)
            XCTAssertNil(wal.range(of: Data(word.utf8)), word)
        }
    }

    func testBlobLayoutMatchesAndroid() throws {
        let master = SymmetricKey(size: .bits256)
        let archive = try Archive(path: path, keys: EphemeralMasterKeyStore(key: master))
        _ = try archive.save(IncomingNotification(app: "A", title: "T", body: "B", time: 7))
        // vault: 12 byte nonce + 32 byte key + 16 byte tag, sealed with "archive-v2".
        let wrapped = try XCTUnwrap(rawBlobs("SELECT wrapped FROM vault").first)
        XCTAssertEqual(wrapped.count, 12 + 32 + 16)
        let session = try AES.GCM.open(AES.GCM.SealedBox(combined: wrapped), using: master, authenticating: Data("archive-v2".utf8))
        let body = try XCTUnwrap(rawBlobs("SELECT body FROM changes").first)
        let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: body), using: SymmetricKey(data: session), authenticating: Data("text:1".utf8))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: plain) as? [String: Any])
        XCTAssertEqual(json["title"] as? String, "T")
        XCTAssertEqual(json["observed"] as? Bool, false)
        // Wrong associated data must fail.
        XCTAssertThrowsError(try AES.GCM.open(AES.GCM.SealedBox(combined: body), using: SymmetricKey(data: session), authenticating: Data("text:2".utf8)))
        let db = try Database(path: path)
        XCTAssertEqual(try db.scalar("PRAGMA user_version"), 3)
    }

    func testWrongMasterKeyCannotOpen() throws {
        _ = try Archive(path: path, keys: EphemeralMasterKeyStore())
        XCTAssertThrowsError(try Archive(path: path, keys: EphemeralMasterKeyStore()))
    }

    func testReopenKeepsHistory() throws {
        let keys = EphemeralMasterKeyStore()
        do {
            let archive = try Archive(path: path, keys: keys)
            _ = try archive.save(IncomingNotification(app: "A", title: "bir", body: "", time: 1))
        }
        let again = try Archive(path: path, keys: keys)
        XCTAssertEqual(try again.recent().map(\.title), ["bir"])
    }

    func testDuplicateWithinWindowIsSkipped() throws {
        let archive = try Archive(path: path, keys: EphemeralMasterKeyStore())
        let item = IncomingNotification(app: "A", title: "T", body: "B", time: 10_000)
        XCTAssertEqual(try archive.save(item), .saved(record: 1))
        var twin = item
        twin.time = 12_000
        XCTAssertEqual(try archive.save(twin), .duplicate)
        var later = item
        later.time = 20_000
        XCTAssertEqual(try archive.save(later), .saved(record: 2))
        var other = item
        other.app = "B"
        other.time = 20_001
        XCTAssertEqual(try archive.save(other), .saved(record: 3))
    }

    func testEmptyAndBlocked() throws {
        let archive = try Archive(path: path, keys: EphemeralMasterKeyStore())
        XCTAssertEqual(try archive.save(IncomingNotification(app: "A", title: "  ", body: "\n", time: 1)), .empty)
        _ = try archive.save(IncomingNotification(app: "A", title: "x", body: "", time: 1))
        let db = try Database(path: path)
        try db.run("UPDATE sources SET blocked=1")
        XCTAssertEqual(try archive.save(IncomingNotification(app: "A", title: "y", body: "", time: 100_000)), .blocked)
        XCTAssertEqual(try archive.save(IncomingNotification(app: "", title: "y", body: "", time: 100_000)), .saved(record: 2))
        XCTAssertEqual(try archive.recent().first?.app, "Bilinmeyen uygulama")
    }

    func testSearchUsesFullBlocksAndTail() throws {
        let archive = try Archive(path: path, keys: EphemeralMasterKeyStore())
        for i in 1...130 {
            let body = i == 5 ? "İSTANBUL kargo" : (i == 129 ? "Kargo yolda" : "mesaj \(i)")
            _ = try archive.save(IncomingNotification(app: "Uygulama\(i % 3)", title: "t\(i)", body: body, time: Int64(i) * 10_000))
        }
        XCTAssertEqual(try rawBlobs("SELECT payload FROM search_blocks").count, 1)
        XCTAssertEqual(try archive.search("kargo"), [5, 129])
        XCTAssertEqual(try archive.search("istanbul"), [5])
        XCTAssertEqual(try archive.search("yok-boyle-bir-sey"), [])
    }

    func testConcurrentSaves() throws {
        let archive = try Archive(path: path, keys: EphemeralMasterKeyStore())
        DispatchQueue.concurrentPerform(iterations: 200) { i in
            _ = try? archive.save(IncomingNotification(app: "A\(i % 7)", title: "t\(i)", body: "b\(i)", time: Int64(i) * 10_000))
        }
        XCTAssertEqual(try archive.recent(limit: 250).count, 200)
    }

    func freshSettings() -> PingStowSettings {
        let name = "pingstow.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return PingStowSettings(defaults: defaults)
    }

    func testIntentSkipsWhenRecordingIsOff() async throws {
        let keys = EphemeralMasterKeyStore()
        let file = path
        ArchiveStore.use { try Archive(path: file, keys: keys) }
        ArchiveStore.settings = freshSettings()
        let result = try await SaveNotificationIntent(app: "A", heading: "T", text: "B").perform()
        XCTAssertEqual(result.value, "kayıt kapalı")
        XCTAssertEqual(try Archive(path: file, keys: keys).recent().count, 0)
    }

    func testIntentWritesToArchive() async throws {
        let keys = EphemeralMasterKeyStore()
        let file = path
        ArchiveStore.use { try Archive(path: file, keys: keys) }
        let settings = freshSettings()
        settings.enabled = true
        ArchiveStore.settings = settings
        let intent = SaveNotificationIntent(app: "Sender", heading: "ProbeTitle", text: "ProbeBody272")
        _ = try await intent.perform()
        let rows = try Archive(path: file, keys: keys).recent()
        XCTAssertEqual(rows.map(\.app), ["Sender"])
        XCTAssertEqual(rows.map(\.title), ["ProbeTitle"])
        XCTAssertEqual(rows.map(\.body), ["ProbeBody272"])
        XCTAssertGreaterThan(settings.lastCapture, 0)
    }

    func seed(_ archive: Archive) throws {
        let base = archive.now()
        _ = try archive.save(IncomingNotification(app: "Banka", title: "Ödeme", body: "250 TL", time: base - 3_000_000))
        _ = try archive.save(IncomingNotification(app: "Kargo", title: "Yolda", body: "Paketin çıktı", time: base - 2_000_000))
        _ = try archive.save(IncomingNotification(app: "Banka", title: "Giriş", body: "Yeni cihaz", time: base - 1_000_000))
    }

    func testPageMatchesAndroidShape() throws {
        let archive = try Archive(path: path, keys: EphemeralMasterKeyStore())
        try seed(archive)
        let rows = try archive.page([:])
        XCTAssertEqual(rows.map { $0["title"] as? String }, ["Giriş", "Yolda", "Ödeme"])
        let first = rows[0]
        for key in ["id", "entry", "star", "removed", "picture", "versions", "older", "app", "source", "time", "posted", "title", "body", "observed"] {
            XCTAssertNotNil(first[key], key)
        }
        XCTAssertEqual(first["removed"] as? Int, 0)
        XCTAssertEqual(try archive.page(["q": "PAKETİN"]).map { $0["app"] as? String }, ["Kargo"])
        XCTAssertEqual(try archive.page(["source": "ios:Banka"]).count, 2)
        XCTAssertEqual(try archive.page(["limit": 1]).count, 1)
        let next = try archive.page(["before": rows[0]["time"]!, "cursor": rows[0]["id"]!, "exclude": [rows[0]["entry"]!]])
        XCTAssertEqual(next.map { $0["title"] as? String }, ["Yolda", "Ödeme"])
        XCTAssertEqual(try archive.page(["id": rows[0]["entry"]!]).count, 1)
    }

    func testSourcesPolicyFavoriteAndDelete() throws {
        let archive = try Archive(path: path, keys: EphemeralMasterKeyStore())
        try seed(archive)
        var sources = try archive.sources()
        XCTAssertEqual(sources.map { $0["app"] as? String }, ["Banka", "Kargo"])
        XCTAssertEqual(sources[0]["count"] as? Int, 2)
        try archive.setPolicy(source: "ios:Banka", flag: "hidden", value: true)
        XCTAssertEqual(try archive.page([:]).map { $0["app"] as? String }, ["Kargo"])
        XCTAssertEqual(try archive.page(["source": "ios:Banka"]).count, 2)
        try archive.setPolicy(source: "ios:Kargo", flag: "blocked", value: true)
        XCTAssertEqual(try archive.save(IncomingNotification(app: "Kargo", title: "x", body: "", time: archive.now())), .blocked)
        let entry = try XCTUnwrap(try archive.page(["source": "ios:Kargo"]).first?["entry"] as? Int)
        try archive.setFavorite(record: Int64(entry), value: true)
        XCTAssertEqual(try archive.page(["star": true, "source": "ios:Kargo"]).count, 1)
        try archive.delete(["scope": "source", "source": "ios:Banka"])
        sources = try archive.sources()
        XCTAssertEqual(sources.first { $0["app"] as? String == "Banka" }?["count"] as? Int, 0)
        try archive.delete(["scope": "all"])
        XCTAssertEqual(try archive.page(["source": "ios:Kargo"]).count, 0)
        XCTAssertThrowsError(try archive.delete(["scope": "nope"]))
    }

    func testEstimateAndPrune() throws {
        let archive = try Archive(path: path, keys: EphemeralMasterKeyStore())
        let now = archive.now()
        _ = try archive.save(IncomingNotification(app: "A", title: "eski", body: "", time: now - 10 * 86_400_000))
        _ = try archive.save(IncomingNotification(app: "A", title: "yeni", body: "", time: now - 1_000))
        XCTAssertEqual(try archive.estimate(days: 7), 1)
        XCTAssertEqual(try archive.estimate(days: 0), 0)
        try archive.prune(days: 7)
        XCTAssertEqual(try archive.recent().map(\.title), ["yeni"])
        XCTAssertThrowsError(try archive.prune(days: 5))
    }

    func testServiceLockStatusAndMethods() async throws {
        let keys = EphemeralMasterKeyStore()
        let file = path
        let settings = freshSettings()
        var allow = false
        let service = ArchiveService(settings: settings, archive: { try Archive(path: file, keys: keys) }, authenticate: { _ in allow })
        var reply = try await service.handle("status", nil)
        var status = try XCTUnwrap(reply as? [String: Any])
        XCTAssertEqual(status["platform"] as? String, "ios")
        XCTAssertEqual(status["enabled"] as? Bool, false)
        XCTAssertEqual(status["connected"] as? Bool, false)
        _ = try await service.handle("enable", ["value": true])
        XCTAssertTrue(settings.enabled)
        do {
            _ = try await service.handle("lock", ["value": true])
            XCTFail("lock needs authentication")
        } catch let error as ServiceError { XCTAssertEqual(error.code, "auth") }
        allow = true
        _ = try await service.handle("lock", ["value": true])
        service.relock()
        XCTAssertTrue(service.locked)
        reply = try await service.handle("status", nil)
        status = try XCTUnwrap(reply as? [String: Any])
        XCTAssertEqual(status.count, 1)
        do {
            _ = try await service.handle("sources", nil)
            XCTFail("locked archive must refuse")
        } catch let error as ServiceError { XCTAssertEqual(error.code, "locked") }
        _ = try await service.handle("unlock", nil)
        XCTAssertFalse(service.locked)
        reply = try await service.handle("sources", nil)
        XCTAssertEqual((reply as? [[String: Any]])?.count, 0)
        reply = try await service.handle("icon", "ios:A")
        XCTAssertNil(reply)
        _ = try await service.handle("days", ["days": 30])
        XCTAssertEqual(settings.days, 30)
        do {
            _ = try await service.handle("days", ["days": 3])
            XCTFail("invalid days")
        } catch let error as ServiceError { XCTAssertEqual(error.code, "action") }
        do {
            _ = try await service.handle("file", ["mode": "backup"])
            XCTFail("backup is not on iOS yet")
        } catch let error as ServiceError { XCTAssertEqual(error.code, "unsupported") }
    }
}
