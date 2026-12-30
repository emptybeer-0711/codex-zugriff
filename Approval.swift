import AppKit
import ApplicationServices

enum ReviewMode: Int, CaseIterable {
  case ask, auto
  var label: String { self == .ask ? "Aus · Mich fragen" : "Ein · Automatisch prüfen" }
  var names: [String] {
    switch self {
    case .ask:
      return [
        "Ask for approval", "Um Genehmigung bitten", "Nach Genehmigung fragen",
        "Um Freigabe bitten", "Nach Freigabe fragen", "Um Bestätigung bitten",
        "Genehmigung anfordern",
      ]
    case .auto:
      return ["Approve for me", "Für mich genehmigen", "Für mich freigeben", "Für mich bestätigen"]
    }
  }
  static func identify(_ text: String, option: Bool = false) -> ReviewMode? {
    let name = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
    return allCases.first { mode in
      mode.names.contains { value in
        let v = value.lowercased()
        return name == v
          || (option && name.hasPrefix(v + " ") && !name.contains("full access")
            && !name.contains("vollzugriff"))
      }
    }
  }
}

// Only the focused ChatGPT window. Never send keystrokes or interact with dialogs.
struct ApprovalUI {
  let app: NSRunningApplication
  let root: AXUIElement
  let window: AXUIElement
  static func value(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
    var raw: CFTypeRef?
    guard AXUIElementCopyAttributeValue(node, key as CFString, &raw) == .success else { return nil }
    return raw
  }
  static func focused(_ root: AXUIElement) -> AXUIElement? {
    guard let w = value(root, "AXFocusedWindow"), CFGetTypeID(w) == AXUIElementGetTypeID() else {
      return nil
    }
    return (w as! AXUIElement)
  }
  init?(_ app: NSRunningApplication) {
    guard app.bundleIdentifier == target, app.isActive, AXIsProcessTrusted() else { return nil }
    self.app = app
    let r = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(r, 0.3)
    guard let w = Self.focused(r) else { return nil }
    root = r
    window = w
  }
  var active: Bool {
    guard app.isActive, let w = Self.focused(root) else { return false }
    return CFEqual(w, window)
  }
  func children(_ node: AXUIElement) -> [AXUIElement] {
    Self.value(node, "AXChildren") as? [AXUIElement] ?? []
  }
  func role(_ n: AXUIElement) -> String { Self.value(n, "AXRole") as? String ?? "" }
  func names(_ n: AXUIElement) -> [String] {
    ["AXTitle", "AXDescription", "AXHelp"].compactMap { Self.value(n, $0) as? String }
  }
  func press(_ n: AXUIElement) -> Bool {
    guard active, (Self.value(n, "AXEnabled") as? Bool) != false else { return false }
    return AXUIElementPerformAction(n, kAXPressAction as CFString) == .success
  }
  // Skip static text and text inputs. Bound the traversal for large chat windows.
  func find(options: Bool) -> [(AXUIElement, ReviewMode?)] {
    let end = ContinuousClock.now.advanced(by: .seconds(1.5))
    var stack = [window]
    var hits = [(AXUIElement, ReviewMode?)]()
    var count = 0
    while let n = stack.popLast() {
      count += 1
      guard count < 4500, ContinuousClock.now < end else { return [] }
      let r = role(n)
      if [
        "AXStaticText", "AXTextArea", "AXTextField", "AXLink", "AXImage", "AXDialog", "AXSheet",
        "AXList", "AXTable",
      ].contains(r) {
        continue
      }
      if options && ["AXMenuItem", "AXRadioButton", "AXMenuItemRadio", "AXCheckBox"].contains(r) {
        if let m = names(n).compactMap({ ReviewMode.identify($0, option: true) }).first {
          hits.append((n, m))
        }
        continue
      }
      if !options && ["AXButton", "AXPopUpButton", "AXMenuButton"].contains(r) {
        let labels = names(n)
        let mode = labels.compactMap { ReviewMode.identify($0) }.first
        if mode != nil
          || labels.contains(where: {
            ["Change permissions", "Berechtigungen ändern", "Zugriffsrechte ändern"].contains($0)
          })
        {
          hits.append((n, mode))
        }
        continue
      }
      stack.append(contentsOf: children(n))
    }
    return hits
  }
  static func choice(_ modes: [ReviewMode?], _ mode: ReviewMode) -> Int? {
    guard modes.count == 2, modes.contains(.ask), modes.contains(.auto) else { return nil }
    return modes.firstIndex(of: mode)
  }
  func apply(_ wanted: ReviewMode) -> Bool {
    let triggers = find(options: false)
    guard triggers.count == 1, active else { return false }
    if triggers[0].1 == wanted { return true }
    guard press(triggers[0].0) else { return false }
    for _ in 0..<4 {
      Thread.sleep(forTimeInterval: 0.18)
      guard active else { return false }
      let entries = find(options: true)
      guard let i = Self.choice(entries.map { $0.1 }, wanted) else { continue }
      guard press(entries[i].0) else { return false }
      for _ in 0..<3 {
        Thread.sleep(forTimeInterval: 0.23)
        let updated = find(options: false)
        if active && updated.count == 1 && updated[0].1 == wanted { return true }
      }
      return false
    }
    return false
  }
  static func diagnostic() -> String {
    guard AXIsProcessTrusted() else { return "Bedienungshilfen fehlen" }
    guard let app = NSWorkspace.shared.frontmostApplication, let ui = ApprovalUI(app) else {
      return "Kein aktives ChatGPT-Fenster"
    }
    let found = ui.find(options: false)
    guard found.count == 1, let current = found.first?.1 else {
      return "Modus nicht eindeutig lesbar"
    }
    return current.label
  }
  static func test() {
    precondition(ReviewMode.identify("Approve for me") == .auto)
    precondition(ReviewMode.identify("Um Genehmigung bitten") == .ask)
    precondition(
      ReviewMode.identify("Full access") == nil && ReviewMode.identify("Vollzugriff") == nil)
    precondition(choice([.ask, .auto], .auto) == 1 && choice([.auto, .ask], .ask) == 1)
    precondition(choice([.auto], .auto) == nil && choice([.ask, .auto, .auto], .auto) == nil)
  }
}

extension Control {
  func installReviewMenu() {
    menu.addItem(.sectionHeader(title: "Automatische Freigabe · offener Chat"))
    for mode in ReviewMode.allCases {
      reviewItems.append(
        item(
          mode.label + " …", mode == .ask ? "person.crop.circle" : "checkmark.shield",
          #selector(changeReview(_:)),
          mode == .ask
            ? "ChatGPT soll dich bei erweiterten Aktionen fragen."
            : "Geeignete Anfragen automatisch prüfen lassen.", mode.rawValue))
    }
  }
  func showMode(_ mode: ReviewMode?) {
    for entry in reviewItems { entry.state = mode?.rawValue == entry.tag ? .on : .off }
  }
  func readMode() {
    showMode(nil)
    guard !switching, AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
      app.bundleIdentifier == target
    else { return }
    DispatchQueue.global(qos: .userInitiated).async {
      guard let ui = ApprovalUI(app) else { return }
      let hits = ui.find(options: false)
      DispatchQueue.main.async {
        guard !self.switching, ui.active, hits.count == 1 else { return }
        self.showMode(hits[0].1)
      }
    }
  }
  @objc func changeReview(_ sender: NSMenuItem) {
    guard !switching, let mode = ReviewMode(rawValue: sender.tag) else { return }
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: target).first
    else {
      alert("ChatGPT öffnen", "Öffne zuerst den Chat, dessen Freigabemodus du ändern möchtest.")
      return
    }
    guard AXIsProcessTrusted() else {
      if alert(
        "Bedienungshilfen für Codex Zugriff",
        "Zum Umschalten muss die Menüleisten-App das Freigabemenü von ChatGPT bedienen. Aktiviere dafür „Codex Zugriff“ unter Bedienungshilfen. Diese weitreichende Erlaubnis ermöglicht die Steuerung anderer Apps. Du kannst sie jederzeit wieder ausschalten.\n\nDanach den gewünschten Chat öffnen und die Auswahl wiederholen. Alternativ direkt unter dem Eingabefeld in ChatGPT umschalten.",
        "Bedienungshilfen öffnen")
      {
        open(3)
      }
      return
    }
    guard app.isActive else {
      app.activate(options: [])
      alert(
        "Chat auswählen",
        "Bring den gewünschten Chat in den Vordergrund und wähle den Modus erneut.")
      app.activate(options: [])
      return
    }
    if mode == .auto {
      guard
        alert(
          "Automatische Prüfung einschalten?",
          "ChatGPT kann geeignete Aktionen außerhalb des Projekts ohne deine persönliche Rückfrage freigeben. Das gilt für den geöffneten Chat. Der Timer für Mac-Rechte schaltet diesen Modus nicht aus. Bitte während des Wechsels im selben Chat bleiben.",
          "Automatisch prüfen")
      else { return }
    }
    switching = true
    showMode(nil)
    for i in reviewItems { i.isEnabled = false }
    app.activate(options: [])
    DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.35) {
      let ok = ApprovalUI(app)?.apply(mode) ?? false
      DispatchQueue.main.async {
        self.switching = false
        for i in self.reviewItems { i.isEnabled = true }
        self.showMode(ok ? mode : nil)
        if !ok {
          self.alert(
            "Modus nicht bestätigt",
            "Bitte prüfe das Menü unter dem Eingabefeld in ChatGPT. Wähle dort „" + mode.names[0]
              + "“. Falls ChatGPT selbst eine Bestätigung verlangt, entscheide dort. Die App bestätigt keine Rückfragen für dich."
          )
        }
      }
    }
  }
}
