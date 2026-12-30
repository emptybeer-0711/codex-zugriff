import Foundation
import SQLite3

enum PermissionStatus {
  static let groups = [
    ["SystemPolicyAllFiles"],
    [
      "SystemPolicyDocumentsFolder", "SystemPolicyDesktopFolder", "SystemPolicyDownloadsFolder",
      "SystemPolicyNetworkVolumes", "SystemPolicyRemovableVolumes",
    ],
    ["AppleEvents"], ["Accessibility"], ["ScreenCapture"], ["Photos", "PhotosAdd"],
  ]
  typealias Records = [String: [Int]]
  static let unreadable = "Status nicht lesbar"
  static let absent = "Keine Entscheidung gespeichert"
  static func label(_ values: [Int], grouped: Bool) -> String {
    guard !values.isEmpty else { return absent }
    let v = Set(values)
    guard v.isSubset(of: [0, 2, 3]) else { return unreadable }
    if v == [2] { return grouped ? "Zugriff erlaubt*" : "Erlaubt" }
    if v == [0] { return grouped ? "Abgelehnt*" : "Abgelehnt" }
    return "Teilweise"
  }
  // Read only the desktop app's recorded decisions. Absence is never a denial.
  static func query(_ db: OpaquePointer, client: String = target) -> Records? {
    var stmt: OpaquePointer?
    let sql =
      "SELECT service,auth_value FROM access WHERE client=? AND client_type=0"
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
    defer { sqlite3_finalize(stmt) }
    guard
      sqlite3_bind_text(stmt, 1, client, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        == SQLITE_OK
    else { return nil }
    var result = [String: [Int]]()
    while true {
      switch sqlite3_step(stmt) {
      case SQLITE_DONE: return result
      case SQLITE_ROW:
        guard let name = sqlite3_column_text(stmt, 0) else { return nil }
        let value =
          sqlite3_column_type(stmt, 1) == SQLITE_INTEGER ? Int(sqlite3_column_int(stmt, 1)) : -1
        result[String(cString: name), default: []].append(value)
      default: return nil
      }
    }
  }
  static func read(_ path: String, client: String = target) -> Records? {
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let handle = db else {
      return nil
    }
    return query(handle, client: client)
  }
  static func labels() -> [String] {
    let path = "/Library/Application Support/com.apple.TCC/TCC.db"
    return labels(system: read(path), user: read(NSHomeDirectory() + path))
  }
  static func labels(system: Records?, user: Records?) -> [String] {
    // An empty result only establishes absence if both queries completed.
    let complete = system != nil && user != nil
    let records = (system ?? [:]).merging(user ?? [:], uniquingKeysWith: +)
    return groups.map { group in
      let values = group.flatMap { records["kTCCService" + $0] ?? [] }
      if !complete && values.isEmpty { return unreadable }
      return label(values, grouped: !complete || group.count > 1 || group == ["AppleEvents"])
    }
  }
  static func test() {
    var db: OpaquePointer?
    precondition(sqlite3_open(":memory:", &db) == SQLITE_OK)
    defer { sqlite3_close(db) }
    precondition(query(db!) == nil)
    precondition(
      sqlite3_exec(
        db,
        "CREATE TABLE access(client,client_type,service,auth_value); INSERT INTO access VALUES ('com.openai.codex',0,'test',2),('other',0,'test',0);",
        nil, nil, nil) == SQLITE_OK)
    precondition(query(db!) == ["test": [2]])
    precondition(query(db!, client: "other") == ["test": [0]])
    precondition(query(db!, client: "unknown") == [:])
    precondition(sqlite3_exec(db, "DELETE FROM access", nil, nil, nil) == SQLITE_OK)
    precondition(query(db!) == [:])
    precondition(labels(system: [:], user: [:]).allSatisfy { $0 == absent })
    for sources: (Records?, Records?) in [(nil, nil), (nil, [:]), ([:], nil)] {
      precondition(labels(system: sources.0, user: sources.1).allSatisfy { $0 == unreadable })
    }
    let partial = labels(system: nil, user: ["kTCCServicePhotos": [2]])
    precondition(partial.last == "Zugriff erlaubt*" && partial.first == unreadable)
    precondition(label([1], grouped: false) == unreadable)
    precondition(
      label([0], grouped: false) == "Abgelehnt" && label([2], grouped: false) == "Erlaubt")
    precondition(
      label([0, 2], grouped: true) == "Teilweise" && label([3], grouped: true) == "Teilweise")
  }
}
