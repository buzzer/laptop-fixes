# Ausführungsplan 2: Live-Lüfterdrehzahl und Zähler „Optionen eingeschaltet“

Dieser Plan ist für ein Modell ohne Vorwissen geschrieben (z. B. Claude Sonnet). Arbeite die Schritte **in Reihenfolge** ab,
prüfe nach jedem Schritt wie angegeben und ändere nichts außerhalb der genannten Dateien.

## 0. Ziel und Rahmen

Zwei Erweiterungen der App `nbook-hx-control/NbookHxControl.ps1`:

1. **Live-Lüfterdrehzahl:** In der Gruppe „Lüfter nach dem Aufwachen“ stehen die aktuellen Drehzahlen beider Lüfter,
   alle 2 s aktualisiert, solange das Fenster offen ist. Dazu EC-Temperatur und EC-Zustand (Hänger ja/nein).
2. **Zähler ganz oben:** Eine Zeile über der Knopfleiste zeigt, wie viele Optionen eingeschaltet sind, von wie vielen möglichen,
   z. B. „9 von 13 Optionen eingeschaltet“.

### Verbindliche Regeln (aus der CLAUDE.md des Nutzers)
- Bezeichner, Docstrings und Kommentare im Code **auf Englisch**.
- Für den Nutzer sichtbare Texte (UI, Meldungen, README) **auf Deutsch**.
- Commits nur, wenn der Nutzer es verlangt. Autor `Sebastian Rockel <152911+buzzer@users.noreply.github.com>`;
  vorher `git config user.email` prüfen. Das Repo liegt auf `\\wsl.localhost\...`, Git meldet dort „dubious ownership“:
  `git -c safe.directory='*' ...` verwenden. **Nicht** die globale Git-Konfiguration ändern.

### Technische Randbedingungen (wie in `PLAN.md`)
- Ziel ist **Windows PowerShell 5.1**. Kein `?.`, kein `??`, kein ternäres `? :`, kein `&&`.
- Alle `.ps1` außer `NbookHxControl.ps1` sind **reines ASCII** (Umlaute als ae/oe/ue). Das gilt auch für die neue Datei
  `fan-monitor.ps1`. `NbookHxControl.ps1` bleibt **UTF-8 mit BOM**; nach dem Bearbeiten prüfen, dass die ersten drei Bytes
  `EF BB BF` sind.
- `.gitattributes`: `*.ps1 eol=crlf`, `*.md eol=lf`.

### Lies zuerst
- `nbook-hx-control/NbookHxControl.ps1` komplett (Aufbau: Katalog, `RunChild`, `Invoke-Tick`, `Build-Measures`, XAML, `-NoShow`).
- `nbook-hx-ec-fan-wake/ec-wake-fix.ps1` (C#-Klasse `EcFix`: EC-Lesezugriff über inpoutx64, Treiber starten/stoppen).
- `nbook-hx-ec-fan-wake/analysis/EC-Registerkarte.md`, Abschnitte zu 0x40, 0x4B/0x4D, 0x70, 0x76–0x7A.

---

## 1. Hintergrund: Warum die Drehzahl nicht trivial ist

- Die Drehzahlen liegen nur im Embedded Controller (EC): **Lüfter 1 = EC[0x76] * 256 + EC[0x77]**,
  **Lüfter 2 = EC[0x79] * 256 + EC[0x7A]** (Big Endian, U/min). Windows/WMI liefert sie nicht (keine ACPI-Lüfter, kein `_FST`).
  Die MMIO-Einblendung des EC liefert unter HVCI nur Nullen. Es bleibt der **Port-Zugriff über `inpoutx64.sys`**.
- `inpoutx64` ist ein **bekannt angreifbarer Treiber**. Die Maßnahme `Inpoutx64` (Stabilität) hält ihn auf `Start=4`
  (deaktiviert), der EC Wake Fix startet ihn nur für Sekunden. Daran darf sich im Ruhezustand nichts ändern.
- `EcFix.Open()` öffnet `\\.\inpoutx64` mit **ShareMode 0 (exklusiv)**. Hält die App das Handle dauerhaft offen,
  scheitert der EC Wake Fix nach dem Aufwachen mit „CreateFile Fehler“. **Das darf nicht passieren.**
- Gleichzeitige EC-Zugriffe zweier Prozesse stören das EC-Protokoll (Befehl/Adresse/Daten über Port 0x66/0x62).

### Daraus folgende Entscheidungen
1. Die App bekommt **keine eigene EC-Logik** (Grundsatz der App). Neu ist ein Skript im Fix-Ordner:
   `nbook-hx-ec-fan-wake/fan-monitor.ps1`. Die App startet es als Kindprozess und liest dessen Ausgabe zeilenweise.
2. **Treiber nur, solange die Live-Anzeige läuft:** Start mit `sc config demand` → `sc start` → **sofort wieder
   `sc config disabled`**. Ein laufender Treiber bleibt geladen, der Starttyp ist aber sofort wieder 4. So bleibt die
   Stabilitäts-Maßnahme `Inpoutx64` grün, und stürzt etwas ab, ist der Treiber spätestens nach dem Neustart weg.
   Beim Ende: `sc stop inpoutx64`, Starttyp 4 sicherstellen.
3. **Handle nur pro Messung:** Je Messung `Open()` → 6 Register lesen → `Close()`. Zwischen den Messungen ist der Treiber
   frei für den EC Wake Fix.
4. **Gemeinsamer Mutex** `Global\NbookHxEcAccess` für alle EC-Zugriffe: `fan-monitor.ps1` hält ihn je Messung,
   `ec-wake-fix.ps1` hält ihn für seine ganze Prüfung (Start-Driver … Stop-Driver). Der Fix gewinnt immer: der Monitor wartet
   höchstens 100 ms und überspringt sonst die Messung.
5. **Ein-/Ausschalter in der App:** Checkbox „Live“ in der Lüfter-Gruppe. **Standard: an** (der Nutzer wünscht eine
   Live-Anzeige, mit ihm so geklärt). Aus = Kindprozess beenden, Treiber stoppen. Die Wahl wird nicht gespeichert.

---

## 2. Neues Skript `nbook-hx-ec-fan-wake/fan-monitor.ps1` (ASCII)

Kopfkommentar (Englisch): Zweck, „READ-ONLY EC access (command 0x80 only)“, Aufrufbeispiele, Hinweis auf Treiberstart.

```
param(
    [int]$IntervalMs = 2000,
    [int]$ParentPid = 0,      # exit when this process is gone
    [string]$StopEvent = '',  # name of an EventWaitHandle; exit when it is set
    [switch]$Once             # one sample, then exit (self-test)
)
```

### 2a. EC-Zugriff
- C#-Klasse **`EcRead`** (eigener Name, damit es keinen Konflikt mit `EcFix`/`EcPort` gibt) aus `ec-wake-fix.ps1` übernehmen,
  aber **nur lesend**: `Out()` erlaubt ausschließlich `0x80` an Port 0x66 und Adressen an Port 0x62
  (wie `EcPort` in `analysis/tools/ec-monitor.ps1`). Kein `SetOsReady`, kein `Send86`.
- `Open()` gibt `null` oder einen Fehlertext zurück, `Close()` gibt das Handle frei, `Read(addr)` liefert 0–255 oder -1.

### 2b. Treiber
- Zu Beginn: Ist der Dienst `inpoutx64` nicht installiert (`Get-Service inpoutx64` liefert nichts) → eine JSON-Zeile
  `{"Error":"inpoutx64 nicht installiert"}` ausgeben, Exit 0.
- Funktion `Ensure-Driver`: Läuft der Dienst nicht → `sc.exe config inpoutx64 start= demand`, `sc.exe start inpoutx64`,
  `sc.exe config inpoutx64 start= disabled`, 800 ms warten. Vor **jeder** Messung aufrufen (der EC Wake Fix stoppt den
  Treiber am Ende seiner Prüfung; dann startet der Monitor ihn neu).
- `finally` am Skriptende: Mutex holen (max. 5 s), `sc.exe stop inpoutx64`, `sc.exe config inpoutx64 start= disabled`,
  Mutex freigeben.

### 2c. Eine Messung (`Get-Sample`)
1. Mutex `Global\NbookHxEcAccess` (`New-Object System.Threading.Mutex($false, 'Global\NbookHxEcAccess')`) mit
   `WaitOne(100)` holen. `AbandonedMutexException` als „erhalten“ behandeln. Nicht erhalten → `{"Busy":true}` ausgeben.
2. `Ensure-Driver`, `Open()`, Register lesen, `Close()` in `finally`, Mutex freigeben in `finally`.
3. Gelesen werden: 0x76, 0x77, 0x79, 0x7A (Drehzahlen), 0x70 (TSRC, °C), 0x40 (Hänger-Merkmal).
   **Konsistenz der 16-Bit-Werte:** High, Low, High erneut lesen; weicht das zweite High ab, einmal wiederholen.
   Ein Wert < 0 → Feld `null`.
4. Ausgabe: **eine** JSON-Zeile (`ConvertTo-Json -Compress`), danach `[Console]::Out.Flush()`:
   ```
   {"Time":"14:38:45","Rpm1":2010,"Rpm2":2207,"TempC":54,"Reg40":17}
   ```
   Fehler beim Öffnen/Lesen → `{"Time":"…","Error":"<Text>"}`; das Skript läuft weiter.

### 2d. Schleife
```
do {
    Get-Sample
    if ($Once) { break }
    if ($ParentPid -and -not (Get-Process -Id $ParentPid -ErrorAction SilentlyContinue)) { break }
    # sleep, but wake up immediately when the app sets the stop event
    if ($evt) { if ($evt.WaitOne($IntervalMs)) { break } } else { Start-Sleep -Milliseconds $IntervalMs }
} while ($true)
```
`$evt` = `[System.Threading.EventWaitHandle]::OpenExisting($StopEvent)`, wenn `$StopEvent` gesetzt (Fehler → `$null`).
Schlägt das Schreiben auf stdout fehl (Elternprozess weg, Pipe zu), Schleife beenden; das `finally` räumt auf.

### 2e. Prüfen
- Parser-Check (siehe Abschnitt 6, Punkt 1).
- `grep -P '[^\x00-\x7F]' nbook-hx-ec-fan-wake/fan-monitor.ps1` → keine Treffer.
- **Nicht selbst ausführen** (braucht Admin und lädt den Treiber). Kommt in die Checkliste für den Nutzer.

---

## 3. `nbook-hx-ec-fan-wake/ec-wake-fix.ps1`: Mutex ergänzen

- Vor dem ersten `Start-Driver` (jeweils für Prüfung 1 und Prüfung 2): Mutex `Global\NbookHxEcAccess` holen, `WaitOne(10000)`.
  `AbandonedMutexException` = erhalten. Nicht erhalten → loggen `"Mutex nicht erhalten, pruefe trotzdem"` und weitermachen
  (der Fix hat Vorrang; die Live-Anzeige ist nur Komfort).
- Freigeben im `finally` **nach** `Stop-Driver`. Mutex-Objekt einmal oben im Skript anlegen.
- Sonst nichts ändern. Der Fix läuft als SYSTEM, die App als Admin: `Global\`-Namen funktionieren für beide.
- **Wichtig für den Nutzer:** Die installierte Kopie liegt in `C:\ProgramData\EcWakeFix\`. Die Änderung wirkt erst nach
  erneutem `install.ps1` (in der App: EC Wake Fix aus und wieder ein). In README und Abschlussbericht erwähnen.
- Prüfen: Parser-Check, ASCII-Check.

---

## 4. App: Live-Anzeige in der Lüfter-Gruppe (`NbookHxControl.ps1`)

### 4a. Zustand
In `$global:App` ergänzen:
```
Fan = @{
    Queue   = New-Object System.Collections.Concurrent.ConcurrentQueue[string]
    PS      = $null          # runspace running the child process
    Handle  = $null
    Event   = $null          # EventWaitHandle that tells the child to stop
    Enabled = $true          # state of the "Live" check box
    Last    = $null          # last parsed sample (PSCustomObject)
    Text    = $null          # TextBlock in the fan group (recreated by Build-Measures)
    Check   = $null          # CheckBox "Live"
}
```

### 4b. Kindprozess starten/stoppen
- **Nicht** `Start-AppJob` verwenden: `App.Job` ist für Aktionen und Status reserviert und sperrt die Knöpfe.
  Eigener Runspace wie in `Start-AppJob`, aber mit eigenem Scriptblock `$global:App.FanJob`:
  - startet `powershell.exe` mit `Get-ChildCommand 'nbook-hx-ec-fan-wake\fan-monitor.ps1' "-ParentPid $PID -StopEvent '<name>'"`
    (gleiche `ProcessStartInfo`-Einstellungen wie `RunChild`),
  - liest stdout zeilenweise in `App.Fan.Queue`, stderr parallel (`ReadToEndAsync`) und hängt Fehlerzeilen als
    `{"Error":"…"}` an.
- Ereignisname: `"NbookHxFanStop_$PID"`, erzeugt in der App mit
  `New-Object System.Threading.EventWaitHandle($false, 'ManualReset', $name)` **bevor** das Kind startet.
- `Start-FanMonitor`: nur wenn `Enabled` und noch kein Runspace läuft.
- `Stop-FanMonitor([int]$waitMs = 3000)`: Ereignis setzen, bis `$waitMs` warten, bis `Handle.IsCompleted`; dann Runspace
  `Dispose()`, `PS/Handle = $null`, `Last = $null`. Im Runspace muss der Kindprozess nach dem Ende der Lesschleife
  mit `WaitForExit(3000)` abgewartet werden; läuft er dann noch, `Kill()` (der Treiber bleibt dann bis zum nächsten
  Stopp durch den EC Wake Fix oder bis zum Neustart geladen, Starttyp ist trotzdem 4).
- Aufrufe:
  - `Start-FanMonitor` in `$win.Add_ContentRendered` (nach `Update-Status`).
  - `Stop-FanMonitor` in `$win.Add_Closing`, **nur wenn das Schließen nicht abgebrochen wird** (also nach der Prüfung auf
    `App.Job`).
  - Checkbox „Live“: `Checked` → `Enabled = $true; Start-FanMonitor`, `Unchecked` → `Enabled = $false; Stop-FanMonitor`.
  - Vor dem Ein-/Ausschalten der Maßnahmen `EcWakeFix` und `Inpoutx64` (in `Invoke-Measure`, vor `Start-AppJob`):
    `Stop-FanMonitor`; im `$onDone` danach wieder `Start-FanMonitor`. (Sonst kollidiert `install/uninstall` bzw. das
    Setzen des Starttyps mit dem laufenden Treiber.)
  - Im `-NoShow`-Selbsttest **nicht** starten.

### 4c. Anzeige
- In `Build-Measures`, beim Aufbau der Gruppe mit `Fix = 'ec'`, **nach** den Maßnahmenzeilen und vor den Info-Zeilen,
  eine Zeile einfügen (eigene Funktion `New-FanRow`):
  - links (Einzug wie die Info-Zeilen, `Margin 24,4,4,0`) ein `TextBlock` mit Größe 12, gespeichert in `App.Fan.Text`,
  - rechts eine `CheckBox` „Live“ (Zustand aus `App.Fan.Enabled`), gespeichert in `App.Fan.Check`, Handler wie oben.
    Die CheckBox braucht `Foreground` über `SetResourceReference(..., 'Fg')`, damit sie im Dunkelmodus lesbar ist.
  - Text sofort mit `Update-FanText` füllen (die Zeile wird bei jedem Status-Update neu gebaut).
- `Update-FanText` setzt den Text aus `App.Fan.Last`:
  | Lage | Text |
  |---|---|
  | `Enabled` aus | `Live-Anzeige aus` (Pinsel `Sub`) |
  | noch keine Messung | `Lüfterdrehzahl wird gelesen …` (Pinsel `Sub`) |
  | `Error` gesetzt | `Lüfterdrehzahl nicht lesbar: <Error>` (Pinsel `Error`) |
  | Messung ok | `Lüfter 1: 2010 U/min · Lüfter 2: 2207 U/min · EC-Temperatur 54 °C · EC-Regelung: normal (Stand 14:38:45)` |
  - „EC-Regelung“: `Reg40 = 0` → `hängt (0x40 = 0x00)` mit Pinsel `Error`; sonst `normal`. (Laut Registerkarte ist
    0x40 = 0x00 genau der Hängerzustand, den der Fix behebt; das ist für den Nutzer die wertvollste Zusatzinfo.)
  - Fehlende Einzelwerte (`null`) als `?` anzeigen.
  - `Busy`-Zeilen ändern die Anzeige nicht (letzter Wert bleibt).
  - Ist die letzte Messung älter als 10 s: ` – veraltet` anhängen (z. B. nach dem Aufwachen).
- In `Invoke-Tick`: `App.Fan.Queue` vollständig leeren, jede Zeile mit `ConvertFrom-Json` lesen (Fehler ignorieren),
  die letzte gültige in `App.Fan.Last` (mit Empfangszeit `[datetime]::Now` als Zusatzfeld) und danach `Update-FanText`
  aufrufen, aber nur wenn sich etwas geändert hat oder alle 5 Ticks (für „veraltet“).
  Ist der Fan-Runspace unerwartet fertig (`Handle.IsCompleted` und `Enabled`), aufräumen und den Text
  `Live-Anzeige beendet` setzen; **nicht** automatisch neu starten (kein Neustart-Karussell). Die Checkbox aus und wieder
  ein startet neu.
- Der Text darf **keinen** Neuaufbau des Panels auslösen: nur `App.Fan.Text.Text` setzen.

### 4d. Prüfen
- Parser-Check, BOM-Check.
- `-NoShow`: Ausgabe enthält eine neue Zeile `Lüfterzeile: vorhanden` (in `New-FanRow` in `App.Built` eintragen,
  z. B. `'FanRow           live=an'`). Status der ec-Gruppe ein Fehler → keine Lüfterzeile, kein Absturz.
- `-NoShow -Screenshot`: Bild ansehen, Zeile „Lüfterdrehzahl wird gelesen …“ und Checkbox sichtbar, hell und dunkel.

---

## 5. App: Zähler „Optionen eingeschaltet“

### 5a. Zählregel (in `Build-Measures`, beim Durchlauf über den Katalog)
- **Eingeschaltet** = Maßnahme gefunden und `$m.Active` ist wahr.
- **Möglich** = Maßnahme gefunden und `$m.Present` ist wahr (nicht vorhandene Geräte/Treiber lassen sich nicht einschalten).
- **Nicht verfügbar** = Maßnahme gefunden und `-not $m.Present`.
- **Unbekannt** = Gruppe mit Status-Fehler oder Maßnahme fehlt im Status: die Katalogeinträge dieser Gruppe zählen.
  Vorsicht: Die Gruppen „Stabilität“ und „Stabilität (optional)“ haben denselben Fix; im Fehlerfall je Gruppe nur ihre
  eigenen Katalogeinträge zählen (sie werden ohnehin je Gruppe gefiltert).
- **Wirkt nach Neustart** = Anzahl mit `$m.RebootPending`.
- Optionale Maßnahmen zählen voll mit, zusätzlich separat: eingeschaltet/möglich unter den optionalen.
- Katalog hat 14 Einträge; Summe aus Möglich + Nicht verfügbar + Unbekannt muss 14 ergeben (im Selbsttest prüfen).

### 5b. Anzeige
- XAML: über der vorhandenen Knopfleiste ein neues `TextBlock x:Name="TxtSummary"` mit `DockPanel.Dock="Top"`,
  `Margin="10,10,10,0"`, `FontSize="18"`, `FontWeight="SemiBold"`, Startwert `Lese Status …`.
  Dazu darunter ein kleines `TextBlock x:Name="TxtSummaryDetail"` (`FontSize="12"`, `Foreground="{DynamicResource Sub}"`).
  Beide Namen in `$names` aufnehmen (die `FindName`-Prüfung meldet sonst fehlende Elemente).
- Text:
  - Hauptzeile: `9 von 13 Optionen eingeschaltet`
  - Detailzeile, nur nicht-leere Teile, mit ` · ` verbunden:
    `davon optional: 1 von 4` · `1 nicht verfügbar` · `2 wirken erst nach Neustart` · `3 unbekannt (Status nicht lesbar)`
- Farbe der Hauptzeile: Akzent (`Accent`), wenn alle möglichen **nicht-optionalen** eingeschaltet sind, sonst `Fg`.
  Per `SetResourceReference`, damit der Theme-Wechsel greift.
- Gesetzt am Ende von `Build-Measures` über eine Funktion `Update-Summary($counts)`.

### 5c. Prüfen
- `-NoShow`-Ausgabe um eine Zeile ergänzen: `Zusammenfassung: <Hauptzeile> | <Detailzeile>`.
- Plausibel gegen die Zeilenliste der Ausgabe (`DotOn` = eingeschaltet, `DotPending` je nach `Active`): von Hand nachzählen.

---

## 6. Verifikation (in dieser Reihenfolge)

1. **Parser** über alle geänderten/neuen `.ps1`:
   ```
   foreach ($f in 'nbook-hx-control\NbookHxControl.ps1','nbook-hx-ec-fan-wake\fan-monitor.ps1','nbook-hx-ec-fan-wake\ec-wake-fix.ps1') {
       $e = $null; [void][System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path $f), [ref]$null, [ref]$e)
       "$f : $($e.Count) Fehler"; $e | ForEach-Object { $_.Message }
   }
   ```
   Mit `powershell.exe` (5.1) ausführen, nicht mit pwsh.
2. **Encoding:** `NbookHxControl.ps1` beginnt mit `EF BB BF`; die beiden anderen Dateien sind reines ASCII.
3. **Selbsttest ohne Admin:**
   `powershell -ExecutionPolicy Bypass -File .\nbook-hx-control\NbookHxControl.ps1 -NoShow -Screenshot <Scratchpad>\app-light.png -Theme light`
   und dasselbe mit `-Theme dark`. Erwartet: keine Fehler, Zeilen `Lüfterzeile` und `Zusammenfassung`, Bilder ansehen.
   Hinweis: Das Repo liegt auf `\\wsl.localhost\...`; die Skripte aus Windows heraus starten.
4. **Auf dem Gerät des Nutzers (nicht selbst ausführen, dem Nutzer als Checkliste nennen):**
   1. EC Wake Fix einmal aus- und wieder einschalten (installiert die Version mit Mutex).
   2. App starten → nach ≤ 3 s Drehzahlen sichtbar; Werte steigen unter Last (z. B. Benchmark) innerhalb von ~20 s.
   3. Checkbox „Live“ aus → `Get-Service inpoutx64` zeigt `Stopped`, Starttyp `Disabled`. Wieder an → Werte kommen zurück.
   4. Während die Live-Anzeige läuft: `(Get-ItemProperty HKLM:\SYSTEM\CurrentControlSet\Services\inpoutx64).Start` ist `4`,
      die Stabilitäts-Maßnahme „inpoutx64 dauerhaft deaktiviert“ bleibt grün.
   5. Standby mit offener App, aufwachen → `C:\ProgramData\EcWakeFix\ec-wake-fix.log` zeigt Prüfung 1 und 2 **ohne**
      „CreateFile Fehler“; die App zeigt kurz „veraltet“, dann wieder aktuelle Werte.
   6. App schließen → Dienst `inpoutx64` ist `Stopped`/`Disabled`, kein `powershell.exe` mit `fan-monitor.ps1` mehr
      (`Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Select CommandLine`).
   7. Zähler oben passt zu den grünen Punkten; eine Maßnahme ausschalten → Zähler sinkt um 1.

Keine Maßnahme selbst schalten, den Treiber nicht selbst starten. Alles in Punkt 4 ändert das System des Nutzers.

## 7. Dokumentation (Deutsch, LF)
- `nbook-hx-control/README.md`, Abschnitt „Bedienung“: Zähler oben (Zählregel in einem Satz) und Live-Anzeige der Lüfter
  (Werte, „EC-Regelung hängt“, Checkbox „Live“, Treiber läuft nur bei eingeschalteter Live-Anzeige, Starttyp bleibt
  deaktiviert).
- `nbook-hx-ec-fan-wake/README.md`: `fan-monitor.ps1` in die Dateiliste, Mutex `Global\NbookHxEcAccess` erwähnen,
  Hinweis „nach Update einmal `install.ps1` ausführen“.
- `nbook-hx-stability/README.md`, Zeile `Inpoutx64`: Satz ergänzen, dass auch die Live-Anzeige der App den Treiber nur
  zeitweise startet und den Starttyp deaktiviert lässt.

## 8. Abschluss
- Nicht committen, außer der Nutzer verlangt es. Wenn ja: ein Commit für `fan-monitor.ps1` + Mutex im Fix + Fix-README,
  ein Commit für App + App-README (+ Stabilitäts-README). Autor und Mail wie in Abschnitt 0.
- Dem Nutzer auf Deutsch berichten: was gebaut wurde, was geprüft wurde (Punkte 1–3 mit Ergebnis), was er auf dem Gerät
  testen muss (Punkt 4).
