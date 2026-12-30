import AppKit
import LocalAuthentication

let target = "com.openai.codex"
let services = [
  ("SystemPolicyAllFiles", "Festplattenvollzugriff"), ("SystemPolicyAppData", "App-Daten"),
  ("SystemPolicyDocumentsFolder", "Dokumente"), ("SystemPolicyDesktopFolder", "Schreibtisch"),
  ("SystemPolicyDownloadsFolder", "Downloads"), ("SystemPolicyNetworkVolumes", "Netzlaufwerke"),
  ("SystemPolicyRemovableVolumes", "Wechseldatenträger"), ("AppleEvents", "Automation"),
  ("Accessibility", "Bedienungshilfen"), ("ScreenCapture", "Bildschirmaufnahme"),
  ("Photos", "Fotos"), ("PhotosAdd", "Fotos hinzufügen"),
]
func reset(_ run: ([String]) -> Bool) -> [String] {
  services.compactMap { run(["reset", $0.0, target]) ? nil : $0.1 }
}
func tcc(_ args: [String]) -> Bool {
  let p = Process()
  p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
  p.arguments = args
  p.standardOutput = FileHandle.nullDevice
  do {
    try p.run()
    p.waitUntilExit()
    return p.terminationStatus == 0
  } catch { return false }
}
func due(_ deadline: Double, _ now: Double, _ running: Bool) -> Bool {
  deadline != 0 && (!running || (deadline > 0 && now >= deadline))
}
if CommandLine.arguments.contains("--self-test") {
  precondition(!due(0, 100, false) && !due(100, 99, true) && due(100, 100, true))
  precondition(!due(-1, 200, true) && due(-1, 200, false) && due(300, 200, false))
  PermissionStatus.test()
  var calls = Set<String>()
  let failed = reset { args in
    precondition(
      args.count == 3 && args.first == "reset" && args.last == "com.openai.codex"
        && args[1] != "All")
    calls.insert(args[1])
    return args[1] != "Photos"
  }
  precondition(calls.count == 12 && failed == ["Fotos"])
  print("OK: timer, quit, scope, failure reporting")
  exit(0)
}

final class Control: NSObject, NSApplicationDelegate, NSMenuDelegate {
  let bar = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  let menu = NSMenu()
  let status = NSMenuItem()
  let prefs = UserDefaults.standard
  var deadline: Double {
    get { prefs.double(forKey: "deadline") }
    set {
      prefs.set(newValue, forKey: "deadline")
      prefs.synchronize()
    }
  }
  var running: Bool {
    !NSRunningApplication.runningApplications(withBundleIdentifier: target).isEmpty
  }
  var auditWindow: NSWindow?
  var scanning = false
  var busy = false
  var auth: LAContext?
  var generation = 0
  var clockLimit: ContinuousClock.Instant?
  var switching = false
  var reviewItems = [NSMenuItem]()
  var options = [NSMenuItem]()
  var links = [(NSMenuItem, String)]()
  let notice = NSMenuItem()
  var panelsTitle = [String]()
  func header(_ title: String, _ detail: String) {
    let row = NSMenuItem()
    let box = NSView(frame: NSRect(x: 0, y: 0, width: 365, height: 53))
    for (text, y, size, weight) in [
      (title, 27, 14, NSFont.Weight.semibold), (detail, 6, 12, .regular),
    ] {
      let label = NSTextField(labelWithString: text)
      label.font = .systemFont(ofSize: CGFloat(size), weight: weight)
      label.textColor = y == 27 ? .labelColor : .secondaryLabelColor
      label.sizeToFit()
      label.setFrameOrigin(NSPoint(x: 16, y: y))
      box.frame.size.width = max(box.frame.width, label.frame.width + 32)
      box.addSubview(label)
    }
    row.view = box
    menu.addItem(row)
  }
  func refreshLabels(_ states: [String] = PermissionStatus.labels()) {
    let missing = states.contains(PermissionStatus.unreadable)
    let empty = states.contains(PermissionStatus.absent)
    notice.isHidden = !missing && !empty
    notice.title =
      missing && empty
      ? "○ Keine Entscheidung   ? Nicht lesbar"
      : missing ? "? Status nicht lesbar · in macOS prüfen" : "○ Keine Entscheidung gespeichert"
    for ((entry, hint), state) in zip(links, states) {
      let color: NSColor
      switch state {
      case "Erlaubt", "Zugriff erlaubt*": color = .systemGreen
      case "Abgelehnt", "Abgelehnt*": color = .systemRed
      case "Teilweise": color = .systemOrange
      default: color = .systemGray
      }
      let text = state.replacingOccurrences(of: "*", with: " für erfasste Einträge")
      // Menu images can be hidden by macOS. Keep the indicator in the title.
      entry.image = nil
      let symbol =
        state == PermissionStatus.unreadable ? "?" : state == PermissionStatus.absent ? "○" : "●"
      let dot = NSMutableAttributedString(
        string: symbol + "  ",
        attributes: [.foregroundColor: color, .font: NSFont.systemFont(ofSize: 13)])
      dot.append(NSAttributedString(string: panelsTitle[entry.tag]))
      entry.attributedTitle = dot
      entry.toolTip = text + ". " + hint
      entry.setAccessibilityHelp(text + ". " + hint)
    }
  }
  var timer: Timer?
  @discardableResult func item(
    _ title: String, _ symbol: String, _ action: Selector?, _ hint: String, _ tag: Int = 0
  ) -> NSMenuItem {
    let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
    i.target = self
    i.tag = tag
    i.isEnabled = action != nil
    if !["🔴", "🟢", "⏱️"].contains(where: { title.hasPrefix($0) }) {
      i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }
    i.toolTip = hint
    i.setAccessibilityHelp(hint)
    menu.addItem(i)
    return i
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    if CommandLine.arguments.contains("--check-review") {
      print(ApprovalUI.diagnostic())
      exit(0)
    }
    if CommandLine.arguments.contains("--audit-summary") {
      let report = AccessReport.scan()
      print(report.summary)
      exit(0)
    }
    menu.autoenablesItems = false
    menu.delegate = self
    header("ChatGPT auf diesem Mac", "Du erteilst Rechte in macOS. Der Timer hilft beim Entziehen.")
    status.toolTip = "Ein aktiver Timer erfasst auch zuvor gewährte Freigaben."
    status.isEnabled = false
    menu.addItem(status)
    item(
      "Rechte prüfen …", "checklist", #selector(audit),
      "Zeigt die gespeicherten Freigaben für ChatGPT und Codex Zugriff. Ändert keine Rechte.")
    item(
      "🔴  Zugriff entziehen …", "hand.raised", #selector(manual),
      "Zeigt die zwölf Bereiche vor dem gemeinsamen Widerruf.")
    item(
      "🟢  Zugriff erteilen …", "plus.circle", #selector(grant),
      "Wähle einen Bereich und schalte ChatGPT selbst in macOS ein.")
    options.append(
      item(
        "⏱️  Temporären Zugriff einrichten …", "timer", #selector(start(_:)),
        "Wähle einen Zeitraum. Nach dem Timerstart öffnet sich die gewünschte Einstellung."))
    menu.addItem(.separator())
    installReviewMenu()
    menu.addItem(.separator())
    header("Einzelne Rechte ändern", "Klick öffnet macOS. Dort schaltest du ChatGPT ein oder aus.")
    notice.isEnabled = false
    menu.addItem(notice)
    for (n, panel) in panels.enumerated() {
      let link = item(
        panel.0 + " …", "arrow.up.forward.square", #selector(settings(_:)), panel.1, n)
      panelsTitle.append(panel.0 + " …")
      links.append((link, panel.1))
    }
    menu.addItem(.separator())
    item(
      "Status verstehen und einrichten …", "questionmark.circle", #selector(setup),
      "Erklärt die Farben und die optionale Statusabfrage.")
    item(
      "Welche Rechte werden entzogen?", "info.circle", #selector(info),
      "Zeigt auch das Ergebnis des letzten Widerrufs.")
    item(
      "Codex Zugriff beenden", "power", #selector(quit),
      "Bei aktivem Timer werden die Freigaben sofort entzogen.")
    if CommandLine.arguments.contains("--check-menu") {
      let actions = menu.items.filter { $0.action != nil }
      precondition(actions.count == 15 && actions.allSatisfy { !($0.toolTip ?? "").isEmpty })
      precondition(links.count == 6 && links.allSatisfy { $0.0.action == #selector(settings(_:)) })
      func verifyDots(_ expected: [NSColor], symbols: String = "●●●●●●") {
        for (i, color) in expected.enumerated() {
          guard let title = links[i].0.attributedTitle else { fatalError("Missing indicator") }
          precondition(title.string == String(Array(symbols)[i]) + "  " + panelsTitle[i])
          precondition(
            (title.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor) == color)
        }
      }
      refreshLabels(PermissionStatus.labels(system: nil, user: [:]))
      verifyDots(Array(repeating: .systemGray, count: 6), symbols: "??????")
      precondition(
        !notice.isHidden
          && links.allSatisfy { $0.0.toolTip?.hasPrefix(PermissionStatus.unreadable) == true })
      refreshLabels(PermissionStatus.labels(system: [:], user: [:]))
      verifyDots(Array(repeating: .systemGray, count: 6), symbols: "○○○○○○")
      precondition(
        !notice.isHidden
          && links.allSatisfy { $0.0.toolTip?.hasPrefix(PermissionStatus.absent) == true })
      refreshLabels([
        "Erlaubt", "Abgelehnt*", "Teilweise", PermissionStatus.unreadable, PermissionStatus.absent,
        "Zugriff erlaubt*",
      ])
      verifyDots(
        [.systemGreen, .systemRed, .systemOrange, .systemGray, .systemGray, .systemGreen],
        symbols: "●●●?○●")
      refreshLabels(Array(repeating: "Erlaubt", count: 6))
      precondition(notice.isHidden)
      verifyDots(Array(repeating: .systemGreen, count: 6))
      for timed in [true, false] {
        let (a, area, period) = picker(timed: timed)
        precondition(area.numberOfItems == (timed ? 7 : 6) && area.indexOfSelectedItem == 1)
        precondition(
          period.itemTitles == durations.map { $0.0 } && durations.map { $0.1 } == [15, 60, -1])
        precondition(
          instructions.count == panels.count && (a.accessoryView?.frame.height ?? 0) > 35)
      }
      AccessReport.test()
      ApprovalUI.test()
      showMode(.ask)
      precondition(reviewItems.map { $0.state } == [.on, .off])
      showMode(nil)
      precondition(reviewItems.allSatisfy { $0.state == .off })
      print("OK: rights check, 15 actions, 6 links, both guides, all durations and status modes")
      exit(0)
    }
    bar.menu = menu
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(closed(_:)), name: NSWorkspace.didTerminateApplicationNotification,
      object: nil)
    let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
    timer = t
    RunLoop.main.add(t, forMode: .common)
    if deadline != 0 { revoke() } else { tick() }
  }
  @objc func wake() { tick() }
  @objc func closed(_ n: Notification) {
    if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
      app.bundleIdentifier == target && deadline != 0
    {
      revoke()
    }
  }
  func menuWillOpen(_ menu: NSMenu) {
    tick()
    refreshLabels()
    readMode()
  }
  func tick() {
    guard !busy else { return }
    let d = deadline
    let now = Date().timeIntervalSince1970
    if d != 0 && (due(d, now, running) || clockLimit.map({ ContinuousClock.now >= $0 }) == true) {
      revoke()
      return
    }
    let failed = prefs.bool(forKey: "failed")
    let remaining = d > 0 ? "\(Int(ceil((d-now)/60))) min" : ""
    status.title =
      d > 0
      ? "Widerruf in \(remaining) oder bei App-Ende"
      : d < 0
        ? "Widerruf beim Beenden von ChatGPT"
        : failed ? "Widerruf unvollständig · bitte prüfen" : "Kein Timer aktiv"
    bar.button?.image = NSImage(
      systemSymbolName: d != 0
        ? "timer" : failed ? "exclamationmark.triangle.fill" : "shield.lefthalf.filled",
      accessibilityDescription: "Codex Zugriff")
    bar.button?.title = remaining.isEmpty ? "" : " " + remaining
    bar.button?.toolTip = "Codex Zugriff · " + status.title
    for i in options { i.isEnabled = d == 0 && auth == nil && !failed }
  }
  @objc func setup() {
    let guide = """
      Grün bedeutet erlaubt, Rot abgelehnt und Orange teilweise erlaubt.

      ○ Keine Entscheidung gespeichert. Beide Datenbanken waren lesbar. Für diesen Bereich wurde kein ChatGPT-Eintrag gefunden. Das kann nach einem Widerruf vorkommen.

      ? Status nicht lesbar. Daten fehlen oder lassen sich nicht zuverlässig auswerten. Keines der beiden Zeichen bestätigt eine Sperre.

      Die Punkte zeigen beim Öffnen gespeicherte Entscheidungen für ChatGPT. Bei mehreren Ordnern oder Apps zählen nur lesbare Einträge. Prüfe einzelne Rechte direkt in macOS.

      Optional kannst du unter „Festplattenvollzugriff“ mit + die App „Codex Zugriff“ aus deinem persönlichen Programme-Ordner hinzufügen. Wähle dafür „Codex Zugriff“, nicht „ChatGPT“.

      Damit kann diese Menüleisten-App auch private Daten wie Mailarchive lesen. Sie fragt lokal nur ChatGPT-Einträge ab. Einzelne Angaben können weiterhin fehlen. Du kannst den Zugriff dort jederzeit ausschalten.

      Öffne danach das Menü erneut. Falls macOS einen Neustart der App verlangt, beachte, dass beim Beenden ein aktiver Timer sofort die Freigaben entzieht.
      """
    if alert("Was bedeuten die Zeichen?", guide, "Festplattenvollzugriff öffnen") { open(0) }
  }
  let scope =
    "Der Widerruf betrifft die ChatGPT-App auf diesem Mac. macOS entfernt auch frühere Ablehnungen und kann erneut fragen.\n\nBetroffene Bereiche\n"
    + services.map { $0.1 }.joined(separator: ", ")
    + ".\n\nNormale Dateirechte und verbundene Onlinedienste bleiben bestehen. Laufende Aufträge werden nicht gestoppt. Beende ChatGPT danach vollständig und öffne es erneut."
  @discardableResult func alert(_ title: String, _ text: String, _ positive: String? = nil) -> Bool
  {
    NSApp.activate(ignoringOtherApps: true)
    let a = NSAlert()
    a.messageText = title
    a.informativeText = text
    a.addButton(withTitle: positive ?? "OK")
    if positive != nil { a.addButton(withTitle: "Abbrechen").keyEquivalent = "\u{1b}" }
    return a.runModal() == .alertFirstButtonReturn
  }
  @objc func info() {
    alert(
      "Codex Zugriff",
      scope + "\n\n" + (prefs.string(forKey: "last") ?? "Noch kein Widerruf protokolliert."))
  }
  @objc func manual() {
    let g = generation
    if alert("ChatGPT die Mac-Freigaben entziehen?", scope, "Jetzt entziehen") && g == generation {
      revoke()
    }
  }
  let panels = [
    ("Festplattenvollzugriff", "Zugriff auf geschützte Daten wie Mailarchive verwalten."),
    ("Dateien & Ordner", "Ordner wie Dokumente und Downloads einzeln freigeben."),
    ("Automation", "Wählen, welche Apps ChatGPT per Skript steuern darf."),
    ("Bedienungshilfen", "Klicks und Texteingaben in anderen Apps erlauben."),
    ("Bildschirmaufnahme", "Zugriff auf sichtbare Bildschirminhalte verwalten."),
    ("Fotos", "Zugriff auf Bilder und Videos der Fotomediathek ändern."),
  ]
  let durations = [("15 Minuten", 15), ("1 Stunde", 60), ("Bis ChatGPT beendet wird", -1)]
  let instructions = [
    "Schalte ChatGPT nur ein, wenn Zugriff auf geschützte Daten wie Mailarchive nötig ist. Für Downloads genügt oft „Dateien & Ordner“.",
    "Öffne den Eintrag ChatGPT und aktiviere nur den gewünschten Ordner, etwa Downloads. Fehlt er, fordere den Zugriff zuerst in ChatGPT an.",
    "Öffne ChatGPT und aktiviere nur die App, die ChatGPT steuern soll. Fehlt sie, starte die entsprechende Aktion zuerst in ChatGPT.",
    "Schalte ChatGPT ein, damit es klicken und Texte eingeben darf.",
    "Schalte ChatGPT ein, damit es Bildschirminhalte erfassen darf.",
    "Wähle bei ChatGPT aus, welche Fotos und Videos du freigeben möchtest.",
  ]
  func picker(timed: Bool) -> (NSAlert, NSPopUpButton, NSPopUpButton) {
    let a = NSAlert()
    let area = NSPopUpButton(frame: .zero, pullsDown: false)
    area.addItems(withTitles: panels.map { $0.0 })
    area.selectItem(at: 1)
    let duration = NSPopUpButton(frame: .zero, pullsDown: false)
    duration.addItems(withTitles: durations.map { $0.0 })
    let group = NSStackView()
    group.orientation = .vertical
    group.alignment = .leading
    group.spacing = 6
    func add(_ name: String, _ button: NSPopUpButton) {
      group.addArrangedSubview(NSTextField(labelWithString: name))
      group.addArrangedSubview(button)
      button.widthAnchor.constraint(equalToConstant: 335).isActive = true
    }
    if timed {
      add("Wann sollen die Freigaben enden?", duration)
      area.addItem(withTitle: "Keine neuen Rechte erteilen")
    }
    add("Welchen Bereich möchtest du öffnen?", area)
    group.frame = NSRect(origin: .zero, size: group.fittingSize)
    a.accessoryView = group
    a.messageText = timed ? "Temporären Zugriff einrichten" : "ChatGPT Zugriff erteilen"
    a.informativeText =
      timed
      ? "Zuerst startest du den Timer. Danach kannst du ChatGPT in macOS selbst freischalten. Der Widerruf betrifft alle zwölf Bereiche, auch bisherige Freigaben."
      : "Wähle einen Bereich. Im nächsten Schritt zeigen wir dir, was du in macOS einschalten musst."
        + (deadline == 0
          ? " Ohne Timer bleiben Freigaben bestehen, bis du sie änderst."
          : " Der laufende Timer gilt auch für neue Freigaben.")
    a.addButton(withTitle: "Weiter")
    a.addButton(withTitle: "Abbrechen").keyEquivalent = "\u{1b}"
    return (a, area, duration)
  }
  @objc func grant() { configure(timed: false) }
  @objc func start(_ sender: NSMenuItem) { configure(timed: true) }
  func configure(timed: Bool) {
    guard auth == nil, !busy else { return }
    if timed {
      guard deadline == 0, !prefs.bool(forKey: "failed") else { return }
      guard running else {
        alert("ChatGPT zuerst starten", "Der Timer gilt für die laufende ChatGPT-App.")
        return
      }
    }
    let g = generation
    NSApp.activate(ignoringOtherApps: true)
    let (a, area, duration) = picker(timed: timed)
    guard a.runModal() == .alertFirstButtonReturn, generation == g else { return }
    let index = area.indexOfSelectedItem
    let hasArea = panels.indices.contains(index)
    let guide = hasArea ? "Öffne in macOS „" + panels[index].0 + "“.\n" + instructions[index] : ""
    if !timed {
      if hasArea
        && alert("„" + panels[index].0 + "“ freigeben", guide, "Systemeinstellungen öffnen")
        && generation == g
      {
        open(index)
      }
      return
    }
    let (period, minutes) = durations[duration.indexOfSelectedItem]
    let next =
      hasArea
      ? "Nach dem Timerstart öffnet sich die Systemeinstellung.\n" + instructions[index] + "\n\n"
      : ""
    guard
      alert(
        "Timer starten · " + period,
        next
          + "Beim Beenden einer der beiden Apps greift der Widerruf sofort, auch bei einem verlangten Neustart. Nach einem Absturz kann er sich bis zum nächsten Start verschieben.\n\n"
          + scope, "Timer starten"), generation == g, running
    else { return }
    let ctx = LAContext()
    auth = ctx
    ctx.evaluatePolicy(
      .deviceOwnerAuthentication, localizedReason: "Automatischen Widerruf für ChatGPT einrichten"
    ) { success, _ in
      DispatchQueue.main.async {
        guard self.auth === ctx else { return }
        self.auth = nil
        guard success, self.running, self.deadline == 0 else {
          self.tick()
          return
        }
        self.deadline = minutes < 0 ? -1 : Date().timeIntervalSince1970 + Double(minutes * 60)
        self.clockLimit =
          minutes < 0 ? nil : ContinuousClock.now.advanced(by: .seconds(minutes * 60))
        self.tick()
        if hasArea && self.deadline != 0 && self.generation == g { self.open(index) }
      }
    }
  }
  func open(_ index: Int) {
    let key = [
      "AllFiles", "FilesAndFolders", "Automation", "Accessibility", "ScreenCapture", "Photos",
    ][index]
    if !NSWorkspace.shared.open(
      URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + key)!)
    {
      alert("Systemeinstellungen öffnen", "Öffne Datenschutz & Sicherheit und wähle ChatGPT.")
    }
  }
  @objc func settings(_ sender: NSMenuItem) { open(sender.tag) }
  func revoke(_ show: Bool = true) {
    guard !busy else { return }
    busy = true
    generation += 1
    auth?.invalidate()
    auth = nil
    deadline = 1
    let errors = reset(tcc)
    let result =
      errors.isEmpty
      ? "macOS hat alle \(services.count) Anfragen zum Widerruf angenommen."
      : "Fehlgeschlagen für " + errors.joined(separator: ", ") + "."
    prefs.set(Date().formatted() + " · " + result, forKey: "last")
    prefs.set(!errors.isEmpty, forKey: "failed")
    clockLimit = nil
    deadline = 0
    busy = false
    tick()
    if show {
      alert(
        "Widerruf für ChatGPT",
        result
          + "\n\nBitte ChatGPT vollständig beenden, neu öffnen und die Einstellungen kontrollieren. Die App kann den effektiven Zugriff nicht auslesen."
      )
    }
  }
  @objc func quit() { NSApp.terminate(nil) }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if deadline != 0 {
      revoke(false)
      if prefs.bool(forKey: "failed")
        && !alert(
          "Widerruf unvollständig", prefs.string(forKey: "last") ?? "Bitte prüfen.",
          "Trotzdem beenden")
      {
        return .terminateCancel
      }
    }
    return .terminateNow
  }
}
let app = NSApplication.shared
let control = Control()
app.delegate = control
app.setActivationPolicy(.accessory)
app.run()
