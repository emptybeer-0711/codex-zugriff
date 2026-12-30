# Codex Zugriff für macOS

**Du hast ChatGPT deine Downloads sortieren lassen. Braucht es morgen noch Zugriff darauf?**

Mit dieser kleinen Menüleisten-App kannst du ChatGPT bestimmte macOS-Freigaben wieder entziehen. Sofort, nach 15 Minuten, nach einer Stunde oder beim Beenden von ChatGPT. Ein unabhängiges Projekt für die Mac-App mit der Kennung `com.openai.codex`.

## Rechte prüfen

Wähle im Schild-Menü **Rechte prüfen …**. Bei jedem Klick entsteht eine neue Momentaufnahme mit Uhrzeit. Sie zeigt die gespeicherten macOS-Entscheidungen für ChatGPT und Codex Zugriff in zwei Spalten. Neben den zwölf Bereichen des Widerrufs enthält der Bericht Kamera, Mikrofon, Kontakte und Kalender. Diese vier zusätzlichen Bereiche prüft die App nur.

Die Kopfzeile nennt die Anzahl lesbarer Datenbanken. Bei **0 von 2** ist der ChatGPT-Status unbekannt. Die eigenen Bedienungshilfen kann das Werkzeug separat direkt prüfen. Für den Freigabemodus öffne den gewünschten Chat im Vordergrund, bevor du den Check startest.

Der Check ändert keine Berechtigungen und testet keine privaten Dateien. Es gibt keine automatische Speicherung des Berichts. **Bericht kopieren** legt ihn auf deinen Wunsch in die Zwischenablage. Prüfe ihn vor dem Teilen.

## So funktioniert es

- **Nur Downloads abschalten?** Klicke im Schild-Menü auf **Dateien & Ordner**. Das öffnet die Systemeinstellungen. Schalte dort unter ChatGPT den Zugriff auf Downloads aus. Prüfe auch den Festplattenvollzugriff.
- **Mehrere Rechte auf einmal entziehen?** Wähle **Zugriff entziehen**. Lies die Liste und bestätige. Speichere vorher deine Arbeit.
- **Zugriff wieder erteilen?** Wähle **Zugriff erteilen**, dann den gewünschten Bereich. Die Anleitung führt dich zu den Systemeinstellungen. Dort schaltest du ChatGPT selbst ein. Ein bereits laufender Timer bleibt aktiv.
- **Später automatisch entziehen?** Starte ChatGPT und wähle **Temporären Zugriff einrichten**. Wähle Dauer und Bereich. Wenn du bereits alle benötigten Rechte vergeben hast, wähle **Keine neuen Rechte erteilen**. Bestätige mit Touch ID oder dem Mac-Passwort. Freigaben erteilst du selbst in macOS. Der Timer erteilt keine Rechte.

**Wichtig:** Der Timer betrifft alle zwölf aufgeführten Bereiche, auch früher erteilte Freigaben. Er endet vorzeitig, wenn du eine der beiden Apps regulär beendest. Nach dem Ruhezustand wird die Frist beim Aufwachen geprüft. Bei einem Absturz oder erzwungenem Beenden kann der Widerruf bis zum nächsten Start von Codex Zugriff ausbleiben.

## Automatische Freigabe im geöffneten Chat (experimentell)

Öffne den gewünschten Chat in der ChatGPT-Mac-App und lass ihn im Vordergrund. Wähle im Schild-Menü unter **Automatische Freigabe** einen Modus.

- **Aus · Mich fragen** wählt „Ask for approval“. Normale Arbeit innerhalb des Projekts kann weiterhin ohne Rückfrage laufen.
- **Ein · Automatisch prüfen** wählt nach Bestätigung „Approve for me“. Dabei können geeignete Aktionen auch außerhalb des Projekts ohne persönliche Rückfrage genehmigt werden.

**Der Timer für Mac-Freigaben ändert diesen Modus nicht.** Stelle ihn bei Bedarf selbst wieder auf „Aus“. Prüfe die Einstellung beim Wechsel des Chats erneut.

Die optionale Funktion braucht unter **Datenschutz & Sicherheit → Bedienungshilfen** die Freigabe für **Codex Zugriff**. Diese weitreichende Erlaubnis ermöglicht die Steuerung anderer Apps. Dazu ist kein Festplattenvollzugriff nötig. Die App sucht im aktiven ChatGPT-Fenster nach den Bedienelementen und simuliert keine Tastatureingaben. Während des Umschaltens im selben Chat bleiben. Bestätigungsdialoge von ChatGPT bleiben dir überlassen.

Ein Häkchen zeigt den beim Öffnen erkannten Modus. Fehlt es, ist der Zustand unbestätigt. Änderungen an ChatGPT, Sprache, Fenstergröße oder verwaltete Profile können die Erkennung verhindern. Prüfe dann das Berechtigungsmenü unter dem Eingabefeld und wähle den Modus dort selbst. Die App wählt keinen Vollzugriff.

## Lokal installieren

Du brauchst einen Mac mit aktuellen Xcode Command Line Tools und einer grafischen Sitzung. Bei Bedarf installierst du die Werkzeuge mit `xcode-select --install`.

Lade über **Code → Download ZIP** den Quellcode herunter und entpacke ihn. Öffne das Terminal im entpackten Ordner und führe diese Befehle aus.

```bash
bash build.sh
```

Der letzte ausgegebene Pfad führt zur erstellten App. Öffne den Pfad im Finder mit **⌘⇧G**, verschiebe die App in deinen Programme-Ordner und starte sie. Oben in der Menüleiste erscheint ein Schild. Der Build ist lokal signiert und enthält zwei Selbsttests mit Testdaten. Dafür werden keine ChatGPT-Rechte geändert.

## Was zeigen die Statuszeichen?

🟢 Erlaubt · 🔴 Abgelehnt · 🟠 Teilweise

- **○ Keine Entscheidung gespeichert** – Beide Datenbanken waren lesbar und enthielten für diesen Bereich keinen passenden ChatGPT-Eintrag. Das kann nach einem Widerruf oder vor der ersten Anfrage vorkommen.
- **? Status nicht lesbar** – Die Abfrage war unvollständig und es fehlt ein passender Eintrag oder ein Wert lässt sich nicht auswerten.

Keines der beiden Zeichen bestätigt eine Sperre.

Die Punkte beziehen sich auf lesbare, gespeicherte Entscheidungen für ChatGPT. Bei unvollständiger Abfrage zählen nur die tatsächlich gefundenen Einträge. Mehrere Ordner oder Apps werden zusammengefasst. Fahre für Details mit der Maus über den Eintrag. Prüfe die wirksamen Rechte unter **Systemeinstellungen → Datenschutz & Sicherheit**.

Die Anzeige liest beim Öffnen des Menüs lokale macOS-Datenschutzdatenbanken schreibgeschützt. Der Rechte-Check berücksichtigt zusätzlich die eigene App-Kennung. Deren internes Format kann sich ändern. Die optionale Einrichtungshilfe erklärt den Festplattenvollzugriff für Codex Zugriff. Dieses weitreichende Recht kann auch den Zugriff auf persönliche Daten ermöglichen. Du kannst es weglassen. Selbst mit diesem Recht können Angaben fehlen.

## Grenzen und Datenschutz

Die App führt Apples `tccutil reset` einzeln für die ChatGPT-Kennung aus. Das entfernt auch frühere Ablehnungen. macOS kann erneut fragen. Nach dem Widerruf ChatGPT vollständig beenden, neu starten und Rechte kontrollieren.

Betroffen sind Festplattenvollzugriff, App-Daten, Dokumente, Schreibtisch, Downloads, Netzlaufwerke, Wechseldatenträger, Automation, Bedienungshilfen, Bildschirmaufnahme, Fotos und das Hinzufügen von Fotos.

Das Werkzeug ist keine vollständige Zugriffssperre. Es beendet keine laufenden Aufträge und ändert weder normale Dateirechte noch die Freigaben separater Terminal-Programme oder verbundener Onlinedienste. Es speichert die Frist und das letzte Befehlsergebnis lokal. Die App selbst benötigt keine Netzwerkverbindung.
