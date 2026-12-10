# Nbook HX Control: Oberfläche für alle Fixes

## Zweck
Ein Fenster für alle Nbook-HX-Fixes in diesem Repo:
[EC Wake Fix](../nbook-hx-ec-fan-wake/), [Bildwiederholrate](../nbook-hx-refresh-rate-power/),
[Akku-Ladegrenze](../nbook-hx-charge-limit/), [Energieeinstellungen](../nbook-hx-power-settings/) und
[Stabilität](../nbook-hx-stability/).
Es zeigt je Maßnahme den Ist-Zustand und schaltet sie ein oder aus.

## Start
Doppelklick auf `start.cmd` und die UAC-Abfrage bestätigen. Die App startet sich selbst mit Administratorrechten neu.

Empfehlung: Das Repo auf ein lokales Windows-Laufwerk klonen (z. B. `C:\Tools\laptop-fixes`). Liegt es unter
`\\wsl.localhost\...`, kann der erhöhte Prozess die Freigabe unter Umständen nicht lesen.

Voraussetzung: Windows PowerShell 5.1 (in Windows enthalten). Kein Build, keine Installation.

### Startmenü und Taskleiste
Einmal im lokalen Klon ausführen (ohne Administratorrechte):
```powershell
powershell -ExecutionPolicy Bypass -File .\install-shortcut.ps1
```
Das legt im Startmenü die Verknüpfung „Nbook HX Control“ mit eigenem Symbol an. Sie startet die App direkt als
Administrator (eine UAC-Abfrage) und ohne kurz aufblitzendes Konsolenfenster. Anheften: Start → „Nbook HX Control“ →
Rechtsklick → „An Taskleiste anheften“. Windows erlaubt das Anheften nur von Hand.

Verknüpfung und App haben dieselbe AppUserModelID (`NbookHx.Control`). Dadurch erscheint das laufende Fenster unter dem
angehefteten Symbol und nicht als eigenes PowerShell-Symbol. Wird der Klon verschoben, das Skript erneut ausführen.
Entfernen: `install-shortcut.ps1 -Remove`, dann das Symbol per Rechtsklick von der Taskleiste lösen.

## Bedienung
- **Zähler ganz oben:** z. B. „13 von 14 Optionen eingeschaltet“. Gezählt werden die Maßnahmen, die sich auf diesem Gerät
  einschalten lassen (Gerät/Treiber vorhanden), davon die aktiven; die Zeile darunter nennt optionale, nicht verfügbare,
  erst nach Neustart wirksame und nicht lesbare Maßnahmen. In Akzentfarbe, wenn alle nicht-optionalen Maßnahmen an sind.
- **Live-Anzeige der Lüfter** (Gruppe „Lüfter nach dem Aufwachen“): Drehzahl beider Lüfter, EC-Temperatur und Zustand der
  EC-Regelung, alle 2 s aus dem Embedded Controller gelesen ([`fan-monitor.ps1`](../nbook-hx-ec-fan-wake/fan-monitor.ps1),
  nur lesend). „EC-Regelung: hängt (0x40 = 0x00)“ ist genau der Zustand, den der EC Wake Fix behebt. „veraltet“ heißt:
  seit über 10 s kein neuer Wert (z. B. direkt nach dem Aufwachen, während der EC Wake Fix prüft).
  Die Checkbox „Live“ (Standard: an, wird nicht gespeichert) schaltet die Anzeige ab. Der Zugriff läuft über den
  signierten Treiber PawnIO (siehe [EC Wake Fix](../nbook-hx-ec-fan-wake/README.md#voraussetzung)); `inpoutx64` wird nicht mehr gebraucht.
- **Farbpunkt je Maßnahme:**
  grün = aktiv, grau = nicht aktiv, hellgrau = Gerät/Treiber/Aufgabe nicht vorhanden, gelb = geändert, wirkt erst nach Neustart.
- **Zeile darunter:** Ist- und Sollwert jeder Prüfung sowie ein Hinweis (z. B. warum „Ausschalten“ gesperrt ist).
  Der Tooltip am Namen erklärt die Maßnahme in einem Satz.
- **Knöpfe:** „Einschalten“ bei nicht aktiven Maßnahmen, „Ausschalten“ bei aktiven.
- **Parameter:** Bildschirm aus und Ruhezustand in Minuten (Netz/Akku, 0 = nie), Bildwiederholrate in Hz
  (Netz: `max` oder Zahl, Akku: Zahl), Ladegrenze in % (aus bei 50–100, an bei 20–99 und kleiner als „aus bei“). Die Felder sind mit dem aktuellen Sollwert vorbelegt.
  „Übernehmen“ schaltet die Maßnahme mit den neuen Werten erneut ein.
- **Aktualisieren** liest den Status neu. Nach jeder Aktion passiert das automatisch.
- **Tabs unten:**
  „Protokoll“ zeigt die Ausgabe der laufenden und letzten Aktionen,
  „Diagnose“ die Diagnosezeilen der Status-Skripte (Treiberversionen, Ereignisse, Standbyzustände),
  „Logs der Fixes“ die letzten Zeilen der Logdateien von EC Wake Fix und Bildwiederholrate.
- Solange eine Aktion läuft, sind alle Knöpfe gesperrt und das Fenster lässt sich nicht schließen.
- **Hell/Dunkel:** Die App folgt dem Windows-Farbmodus für Apps (Einstellungen → Personalisierung → Farben) und schaltet
  im laufenden Betrieb um, auch die Titelleiste. Die Akzentfarbe markiert den gewählten Tab. Fest vorgeben:
  `NbookHxControl.ps1 -Theme dark` bzw. `-Theme light`. Meldungsfenster und Tooltips bleiben im Windows-Standard.

## Was „Ausschalten“ bedeutet
- **Energie und Stabilität:** `uninstall.ps1 -Measures X` stellt den Ausgangswert wieder her, den `apply.ps1` beim ersten
  Lauf in `state.json` gespeichert hat (`C:\ProgramData\NbookHxPower\` bzw. `C:\ProgramData\NbookHxStability\`).
  War der Ausgangswert schon der Fix-Wert oder ist keiner gespeichert, würde „Aus“ nichts ändern. Dann ist der Knopf gesperrt
  und der Tooltip nennt den Grund.
- **EC Wake Fix und Bildwiederholrate:** `uninstall.ps1` entfernt die geplante(n) Aufgabe(n) und den Programmordner.

## Neustart ausstehend
Diese Maßnahmen wirken erst nach einem Neustart: Modern Standby aus, Kernel-Speicherabbild, AMD-GPIO-Treiber,
Slate-Indikator und GPU-Timeout. Ändert `apply.ps1` oder `uninstall.ps1` eine davon, speichert es die Startzeit des
laufenden Windows (`LastBootUpTime`) in `state.json` unter `PendingReboot`. Solange diese Startzeit noch die aktuelle ist,
zeigt die App den Punkt gelb und den Knopf „Jetzt neu starten“. Nach dem Neustart passt die Startzeit nicht mehr und die
Markierung verschwindet von selbst.

## Risiken
- **AMD-GPIO-Treiber ausschalten** installiert die neuere amdgpio2-Version wieder. Mit ihr gab es den Bluescreen 0x133 beim
  Aufwachen (GPIO-Interrupt-Sturm). Die App fragt vorher nach.
- **inpoutx64 ausschalten** setzt den Starttyp des bekannt angreifbaren Port-Treibers zurück. Weder der EC Wake Fix noch
  die Live-Anzeige brauchen ihn noch (sie nutzen PawnIO). Die App fragt vorher nach.
- **Modern Standby aus:** Auf diesem Gerät gibt es kein S3, danach bleibt nur der Ruhezustand. Die App fragt vorher nach.
- Die App läuft mit Administratorrechten und startet die Skripte der Fixes mit denselben Rechten.

## Technik
- Eine Datei `NbookHxControl.ps1` (Windows PowerShell 5.1 + WPF), gespeichert als UTF-8 mit BOM.
- Symbol `NbookHxControl.ico` (16–256 px), erzeugt mit `tools\make-icon.ps1` (WPF-Zeichnung, ohne externe Werkzeuge).
- Die App enthält keine eigene Prüf- oder Schaltlogik. Sie ruft nur die Skripte der Fixes auf:
  Status über `status.ps1 -AsJson` (alle vier parallel), Einschalten über `apply.ps1 -Measures X` bzw. `install.ps1`,
  Ausschalten über `uninstall.ps1 [-Measures X]`. Alle `status.ps1` haben den Schalter `-AsJson`.
- Die Skripte laufen als eigene `powershell.exe`-Prozesse im Hintergrund; das Fenster bleibt bedienbar.
- Selbsttest ohne Fenster und ohne Erhöhung:
  `powershell -ExecutionPolicy Bypass -File .\NbookHxControl.ps1 -NoShow` lädt die Oberfläche, liest den Status und
  listet je Maßnahme Farbe und Knöpfe. Mit `-Screenshot C:\Temp\app.png` (und optional `-Theme dark`) zeichnet er die
  Oberfläche zusätzlich in ein Bild.
- Läuft die App erhöht unter einem anderen Konto als der angemeldete Benutzer, gilt der Farbmodus dieses Admin-Kontos (HKCU).
