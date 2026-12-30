import AppKit
import ApplicationServices
import SwiftUI

struct AccessReport {
  typealias Records = PermissionStatus.Records
  static let areas =
    services + [
      ("Camera", "Kamera"), ("Microphone", "Mikrofon"), ("AddressBook", "Kontakte"),
      ("Calendar", "Kalender"),
    ]
  struct Column {
    let labels: [String]
    let sources: Int
    init(system: Records?, user: Records?, trusted: Bool? = nil) {
      let complete = system != nil && user != nil
      sources = (system == nil ? 0 : 1) + (user == nil ? 0 : 1)
      let values = (system ?? [:]).merging(user ?? [:], uniquingKeysWith: +)
      labels = AccessReport.areas.map { key, _ in
        if key == "Accessibility", let trusted {
          return trusted ? "Aktiv (direkt geprüft)" : "Inaktiv (direkt geprüft)"
        }
        let entries = values["kTCCService" + key] ?? []
        if entries.isEmpty {
          return complete ? PermissionStatus.absent : PermissionStatus.unreadable
        }
        return PermissionStatus.label(entries, grouped: false)
      }
    }
    static func scan(_ id: String, trusted: Bool? = nil) -> Self {
      let path = "/Library/Application Support/com.apple.TCC/TCC.db"
      return Self(
        system: PermissionStatus.read(path, client: id),
        user: PermissionStatus.read(NSHomeDirectory() + path, client: id), trusted: trusted)
    }
  }
  let chat, tool: Column
  let mode: String
  let date = Date()
  static func scan() -> Self {
    let trusted = AXIsProcessTrusted()
    let mode =
      trusted ? ApprovalUI.diagnostic() : "Nicht lesbar · Bedienungshilfen für Codex Zugriff fehlen"
    return Self(
      chat: .scan(target),
      tool: .scan(Bundle.main.bundleIdentifier ?? "local.codexzugriff.menu", trusted: trusted),
      mode: mode)
  }
  var summary: String {
    let sources = min(chat.sources, tool.sources)
    let known = chat.labels.filter {
      $0 != PermissionStatus.absent && $0 != PermissionStatus.unreadable
    }.count
    return
      "ChatGPT · \(known) von \(Self.areas.count) Bereichen mit Entscheidung · \(sources) von 2 Datenbanken lesbar"
  }
  var note: String {
    if min(chat.sources, tool.sources) < 2 {
      return
        "Die Abfrage ist unvollständig. Nur lesbare Einträge zählen. Fehlende Angaben bestätigen keine Sperre. Prüfe einzelne Rechte unter Datenschutz & Sicherheit."
    }
    return
      "Gespeicherte Entscheidungen für beide Apps. Ohne Eintrag ist der Zugriff ungeklärt. Automation fasst mehrere Apps zusammen. Normale Dateirechte und Onlinedienste werden nicht geprüft."
  }
  var text: String {
    let rows = Self.areas.indices.map { i in
      [Self.areas[i].1, chat.labels[i], tool.labels[i]].joined(separator: "\t")
    }
    return
      ([
        "Rechte-Check · " + date.formatted(), summary, "Automatische Freigabe · " + mode,
        "Bereich\tChatGPT\tCodex Zugriff",
      ] + rows + [note]).joined(separator: "\n")
  }
  static func test() {
    let chat = Column(
      system: ["kTCCServiceCamera": [2], "kTCCServiceAppleEvents": [0, 2]], user: [:])
    let tool = Column(system: nil, user: nil, trusted: false)
    let sample = Self(chat: chat, tool: tool, mode: "Test")
    precondition(
      chat.labels.count == 16 && chat.labels[12] == "Erlaubt" && chat.labels[7] == "Teilweise")
    precondition(
      chat.labels[0] == PermissionStatus.absent && tool.labels[0] == PermissionStatus.unreadable)
    precondition(
      tool.labels[8].hasPrefix("Inaktiv")
        && sample.text.contains("Kamera\tErlaubt\tStatus nicht lesbar"))
    let view = NSHostingView(rootView: AuditView(report: sample))
    precondition(view.fittingSize.width > 500 && view.fittingSize.height > 300)
  }
}

struct AuditView: View {
  let report: AccessReport
  @State private var copied = false
  func cell(_ text: String) -> some View {
    let color: Color
    switch text {
    case "Erlaubt", "Aktiv (direkt geprüft)": color = .green
    case "Abgelehnt", "Inaktiv (direkt geprüft)": color = .red
    case "Teilweise": color = .orange
    default: color = .secondary
    }
    return HStack(spacing: 6) {
      Circle().fill(color).frame(width: 8, height: 8)
      Text(text == PermissionStatus.absent ? "Kein Eintrag" : text).font(.system(size: 12))
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Rechte-Check").font(.title.bold())
        Spacer()
        Text(report.date.formatted(date: .abbreviated, time: .standard)).foregroundStyle(.secondary)
      }
      Text(report.summary).font(.headline)
      Text(report.note).font(.callout).fixedSize(horizontal: false, vertical: true)
      Divider()
      HStack {
        Text("Automatische Freigabe").bold()
        Text(report.mode).foregroundStyle(.secondary)
      }
      HStack {
        ForEach(["macOS-Bereich", "ChatGPT", "Codex Zugriff"], id: \.self) { label in
          Text(label).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
        }
      }.padding(.horizontal, 10)
      ScrollView {
        VStack(spacing: 0) {
          ForEach(AccessReport.areas.indices, id: \.self) { i in
            HStack {
              Text(AccessReport.areas[i].1).frame(maxWidth: .infinity, alignment: .leading)
              cell(report.chat.labels[i])
              cell(report.tool.labels[i])
            }.padding(.horizontal, 10).padding(.vertical, 6)
              .background(i.isMultiple(of: 2) ? Color.secondary.opacity(0.09) : Color.clear)
          }
        }
      }
      Divider()
      HStack {
        Text("Momentaufnahme · Keine Rechte geändert").font(.callout).foregroundStyle(.secondary)
        Spacer()
        Button(copied ? "Kopiert" : "Bericht kopieren") {
          NSPasteboard.general.clearContents()
          copied = NSPasteboard.general.setString(report.text, forType: .string)
        }
      }
    }.padding(20).frame(minWidth: 710, minHeight: 420)
  }
}

extension Control {
  @objc func audit() {
    guard !scanning else { return }
    scanning = true
    DispatchQueue.global(qos: .userInitiated).async {
      let report = AccessReport.scan()
      DispatchQueue.main.async {
        self.scanning = false
        let height = min(750, (NSScreen.main?.visibleFrame.height ?? 800) - 70)
        let window =
          self.auditWindow
          ?? NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 740, height: height),
            styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered,
            defer: false)
        window.title = "Codex Zugriff · Rechte prüfen"
        window.isReleasedWhenClosed = false
        let frame = window.frame
        window.contentView = NSHostingView(rootView: AuditView(report: report))
        window.setFrame(frame, display: true)
        if self.auditWindow == nil { window.center() }
        self.auditWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
      }
    }
  }
}
