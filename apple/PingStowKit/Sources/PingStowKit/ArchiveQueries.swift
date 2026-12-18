import Foundation

typealias Args = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func num(_ key: String, _ fallback: Int64 = 0) -> Int64 {
        if let n = self[key] as? NSNumber { return n.int64Value }
        if let n = self[key] as? Int { return Int64(n) }
        if let n = self[key] as? Int64 { return n }
        return fallback
    }
    func str(_ key: String) -> String { self[key] as? String ?? "" }
    func flag(_ key: String) -> Bool { (self[key] as? Bool) ?? (self[key] as? NSNumber)?.boolValue ?? false }
}

/// Screen queries, ported from the Android History class so both apps show
/// the same data for the same Flutter calls.
extension Archive {
    static let allowedDays: Set<Int64> = [0, 7, 30, 90]

    func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    /// History rows. `id` > 0 lists every version of one record.
    public func page(_ args: [String: Any]) throws -> [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        let id = args.num("id")
        let find = id == 0 ? fold(args.str("q").trimmingCharacters(in: .whitespacesAndNewlines)) : ""
        let source = args.str("source")
        let limit = Int(min(max(args.num("limit", 50), 1), 250))
        var conditions: [String] = []
        var params: [Value] = []
        if id > 0 {
            conditions.append("r.id=?")
            params.append(.int(id))
        } else {
            if source.isEmpty {
                conditions.append("s.hidden=0")
            } else {
                conditions.append("r.source=?")
                params.append(.text(hash(source)))
            }
            if args.flag("star") { conditions.append("r.favorite=1") }
            conditions.append("v.at>=? AND v.at<?")
            params.append(.int(args.num("from")))
            params.append(.int(args.num("to", Int64.max)))
        }
        let matching: Set<Int64>? = find.isEmpty ? nil : try matches(find)
        if let matching, matching.isEmpty { return [] }
        if let matching, matching.count <= 500 {
            conditions.append("v.id IN (" + matching.map(String.init).joined(separator: ",") + ")")
        }
        let before = args.num("before")
        if before > 0 {
            conditions.append("(v.at<? OR (v.at=? AND v.id<?))")
            params.append(.int(before))
            params.append(.int(before))
            params.append(.int(args.num("cursor")))
        }
        var seen = Set((args["exclude"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.int64Value })
        let sql = """
            SELECT v.id,r.id,r.favorite,r.removed,v.body,v.picture IS NOT NULL,
            (SELECT COUNT(*) FROM changes c WHERE c.record=r.id),
            (SELECT MAX(id) FROM changes c WHERE c.record=r.id)
            FROM changes v JOIN records r ON r.id=v.record JOIN sources s ON s.code=r.source
            WHERE \(conditions.joined(separator: " AND ")) ORDER BY v.at DESC,v.id DESC
            """
        var rows: [[String: Any]] = []
        struct Done: Error {}
        do {
            try db.query(sql, params) { row in
                if rows.count >= limit { throw Done() }
                let entry = row.int(1)
                if id == 0 && seen.contains(entry) { return }
                if let matching, !matching.contains(row.int(0)) { return }
                let data = try decode(entry, row.blob(4))
                if !find.isEmpty && !["app", "source", "title", "body"].contains(where: { fold(data[$0] as? String ?? "").contains(find) }) { return }
                if id == 0 { seen.insert(entry) }
                rows.append([
                    "id": Int(row.int(0)), "entry": Int(entry), "star": row.int(2) == 1,
                    "removed": Int(row.int(3)), "picture": row.int(5) == 1, "versions": Int(row.int(6)),
                    "older": row.int(7) != row.int(0), "app": data["app"] as? String ?? "",
                    "source": data["source"] as? String ?? "", "time": (data["time"] as? NSNumber)?.intValue ?? 0,
                    "posted": (data["posted"] as? NSNumber)?.intValue ?? 0, "title": data["title"] as? String ?? "",
                    "body": data["body"] as? String ?? "", "observed": data["observed"] as? Bool ?? false,
                ])
            }
        } catch is Done {}
        return rows
    }

    public func picture(_ id: Int64) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        var out: Data?
        try db.query("SELECT record,picture FROM changes WHERE id=? AND picture IS NOT NULL", [.int(id)]) { row in
            out = try unpack("pic:\(row.int(0))", row.blob(1))
        }
        return out
    }

    public func sources() throws -> [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        var rows: [[String: Any]] = []
        try db.query("SELECT code,info,hidden,blocked,(SELECT COUNT(*) FROM records WHERE source=s.code) FROM sources s") { row in
            let code = row.text(0)
            let info = try JSONSerialization.jsonObject(with: unpack("source:\(code)", row.blob(1))) as? [String: Any] ?? [:]
            rows.append([
                "source": info["source"] as? String ?? "", "app": info["app"] as? String ?? "",
                "hidden": row.int(2) == 1, "blocked": row.int(3) == 1, "count": Int(row.int(4)),
            ])
        }
        return rows.sorted { fold($0["app"] as? String ?? "") < fold($1["app"] as? String ?? "") }
    }

    public func setPolicy(source key: String, flag: String, value: Bool) throws {
        guard flag == "hidden" || flag == "blocked" else { throw ArchiveError.corrupt("flag") }
        lock.lock()
        defer { lock.unlock() }
        try db.transaction {
            let label = key.hasPrefix("ios:") ? String(key.dropFirst(4)) : key
            let code = try source(key, label: label)
            try db.run("UPDATE sources SET \(flag)=? WHERE code=?", [.int(value ? 1 : 0), .text(code)])
            if flag == "blocked" && value { try db.run("UPDATE records SET token=NULL WHERE source=?", [.text(code)]) }
        }
    }

    public func setFavorite(record: Int64, value: Bool) throws {
        lock.lock()
        defer { lock.unlock() }
        try db.run("UPDATE records SET favorite=? WHERE id=?", [.int(value ? 1 : 0), .int(record)])
    }

    private func clean() throws {
        try db.exec("DELETE FROM records WHERE NOT EXISTS (SELECT 1 FROM changes WHERE record=records.id)")
        try db.exec("DELETE FROM sources WHERE hidden=0 AND blocked=0 AND NOT EXISTS (SELECT 1 FROM records WHERE source=sources.code)")
    }

    public func delete(_ args: [String: Any]) throws {
        lock.lock()
        defer { lock.unlock() }
        try db.transaction {
            switch args.str("scope") {
            case "source": try db.run("DELETE FROM changes WHERE record IN (SELECT id FROM records WHERE source=?)", [.text(hash(args.str("source")))])
            case "entry": try db.run("DELETE FROM changes WHERE record=?", [.int(args.num("id"))])
            case "version": try db.run("DELETE FROM changes WHERE id=?", [.int(args.num("id"))])
            case "events": try db.run("DELETE FROM events WHERE kind=?", [.text(args.str("kind"))])
            case "all":
                try db.exec("DELETE FROM changes")
                try db.exec("DELETE FROM events")
            default: throw ArchiveError.corrupt("scope")
            }
            try clean()
        }
    }

    private func cutoff(_ days: Int64) -> Int64 { now() - days * 86_400_000 }

    public func estimate(days: Int64) throws -> Int {
        if days <= 0 { return 0 }
        lock.lock()
        defer { lock.unlock() }
        let edge = cutoff(days)
        return Int(try db.scalar("SELECT (SELECT COUNT(*) FROM changes WHERE at<?)+(SELECT COUNT(*) FROM events WHERE at<?)", [.int(edge), .int(edge)]) ?? 0)
    }

    public func prune(days: Int64) throws {
        if days <= 0 { return }
        guard Archive.allowedDays.contains(days) else { throw ArchiveError.corrupt("days") }
        lock.lock()
        defer { lock.unlock() }
        let edge = cutoff(days)
        try db.transaction {
            try db.run("DELETE FROM changes WHERE at<?", [.int(edge)])
            try db.run("DELETE FROM events WHERE at<?", [.int(edge)])
            try clean()
        }
    }

    public func events(kind: String, before: Int64) throws -> [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        var out: [[String: Any]] = []
        try db.query("SELECT id,at,info FROM events WHERE kind=? AND id<? ORDER BY id DESC LIMIT 100", [.text(kind), .int(before)]) { row in
            out.append([
                "id": Int(row.int(0)), "time": Int(row.int(1)),
                "body": String(decoding: try unpack("log:\(kind)", row.blob(2)), as: UTF8.self),
            ])
        }
        return out
    }
}
