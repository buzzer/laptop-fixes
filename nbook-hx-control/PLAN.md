# Ausführungsplan: App „Nbook HX Control“

Dieser Plan ist so geschrieben, dass ihn ein Modell ohne Vorwissen Schritt für Schritt ausführen kann.
Arbeite die Schritte **in Reihenfolge** ab, prüfe nach jedem Schritt wie angegeben und ändere nichts außerhalb der genannten Dateien.

## 0. Ziel und Rahmen

Eine schlanke Windows-App (PowerShell 5.1 + WPF, **eine** `.ps1`, kein Build), die alle Optionen der vier Fixes im Repo
als Schalter zeigt, den Ist-Zustand ausliest und anzeigt und Optionen ein- und ausschaltet. Die App enthält **keine eigene
Prüf- oder Schaltlogik**. Sie ruft die vorhandenen Skripte auf:

- Zustand: `status.ps1 -AsJson` je Fix (in Schritt 1 und 2 zu bauen)
- Einschalten: `apply.ps1 -Measures X` bzw. `install.ps1`
- Ausschalten: `uninstall.ps1 -Measures X` bzw. `uninstall.ps1`

Mit dem Nutzer geklärt:
- Parameter sind in der App einstellbar (Minuten für Bildschirm und Ruhezustand, Hz für Netz und Akku).
- Zusätzlich gibt es Tabs für Diagnose, Logs der Fixes und das Protokoll laufender Aktionen.
- Optionen, die erst nach einem Neustart wirken, werden markiert; die App bietet dann einen Neustart-Knopf an.

### Verbindliche Regeln (aus der CLAUDE.md des Nutzers)
- Bezeichner, Docstrings und Kommentare im Code **auf Englisch**.
- Für den Nutzer sichtbare Texte (UI, Meldungen, README) **auf Deutsch**.
- Commits nur, wenn der Nutzer es verlangt. Autor `Sebastian Rockel <152911+buzzer@users.noreply.github.com>`;
  vorher `git config user.email` prüfen. Das Repo liegt auf `\\wsl.localhost\...`, Git meldet dort „dubious ownership“:
  `git -c safe.directory='*' ...` verwenden oder in WSL arbeiten. **Nicht** die globale Git-Konfiguration ändern.

### Technische Randbedingungen
- Ziel ist **Windows PowerShell 5.1** (`powershell.exe`), nicht pwsh 7. Kein `?.`, kein `??`, kein ternäres `? :`, kein `&&`.
- Alle vorhandenen `.ps1` sind **reines ASCII** (Umlaute als `ae/oe/ue`), weil PS 5.1 Dateien ohne BOM als ANSI liest.
  Regel: Status-, apply- und uninstall-Skripte bleiben ASCII. **Nur** `nbook-hx-control/NbookHxControl.ps1` darf Umlaute
  enthalten und muss dann als **UTF-8 mit BOM** gespeichert werden (siehe Schritt 5.9).
- `.gitattributes`: `*.ps1 eol=crlf`, `*.md eol=lf`. Git normalisiert das selbst, du musst nichts konvertieren.
- Pfade der Zustandsdateien (Originalwerte):
  `C:\ProgramData\NbookHxStability\state.json` und `C:\ProgramData\NbookHxPower\state.json`.
- Die Zustandsdateien werden mit `ConvertTo-Json` geschrieben und mit `ConvertFrom-Json` gelesen. Geladen sind
  verschachtelte Werte `PSCustomObject` und **kein** Hashtable. Darauf achten, wenn Werte ergänzt werden (Helfer in Schritt 3).

## Aktueller Stand (bei Übergabe)

- `nbook-hx-stability/status.ps1` ist **bereits umgebaut** (Schritt 1a erledigt, aber **noch nicht getestet**).
  Lies die Datei zuerst. Sie ist die Vorlage für Muster und JSON-Format aller anderen Status-Skripte.
- Alle anderen Dateien sind unverändert.
- Vergleichsausgabe des **alten** Text-Status: Sie lag im Scratchpad und ist dort eventuell schon gelöscht.
  Neu erzeugen, indem du die alte Version aus Git holst (Schritt 1c).

---

## 1. JSON-Format der Status-Skripte (gemeinsam für alle vier)

`status.ps1` ohne Schalter: Textausgabe **zeichengleich** wie vorher.
`status.ps1 -AsJson`: **genau ein** JSON-Dokument auf stdout und sonst nichts. Format:

```json
{
  "Fix": "stability | power | ec | refresh",
  "Admin": true,
  "StateFile": true,
  "Measures": [
    {
      "Id": "CrashDump",
      "Active": true,
      "Present": true,
      "CanRevert": false,
      "RebootPending": false,
      "Note": "Ausgangswert entspricht dem Fix, Aus aendert nichts",
      "Details": [ { "Name": "Kernel-Speicherabbild", "Current": "CrashDumpEnabled=2", "Target": "CrashDumpEnabled=2", "Ok": true } ],
      "Params": { }
    }
  ],
  "Info": [ { "Name": "...", "Current": "...", "Target": "...", "Ok": true } ],
  "Diagnostics": [ "Textzeile", "..." ],
  "Log": [ "Textzeile", "..." ]
}
```

Bedeutung der Felder:
- `Active`: Alle `Details`-Zeilen dieser Maßnahme sind `Ok`.
- `Present`: Gerät, Dienst, Aufgabe oder Treiber, um das es geht, ist vorhanden. Bei `false` zeigt die App keine Schalter.
- `CanRevert`: `uninstall` würde etwas ändern, weil ein Originalwert gespeichert ist und er vom Fix abweicht.
- `RebootPending`: Eine Änderung wurde seit dem letzten Start gemacht und wirkt erst nach einem Neustart (Schritt 3).
- `Note`: deutscher Hinweis (ASCII) oder `""`.
- `Params`: nur bei Maßnahmen mit Parametern, Schlüssel = Parametername von apply/install, Wert = Zielwert (Schritt 1b, 2b).
- `Info`: Prüfzeilen ohne Maßnahme, nur zum Lesen.
- `Diagnostics`: die Diagnose-Zeilen, die im Textmodus ausgegeben würden.
- `Log`: letzte Zeilen der Logdatei des Fixes, sonst `[]`.

Muster (siehe die fertige `nbook-hx-stability/status.ps1`):
- `Row name current target [measure]` erfasst eine Prüfzeile und gibt sie im Textmodus im alten Format aus.
- `Head` gibt Abschnittsüberschriften der Prüfliste nur im Textmodus aus.
- `Emit` gibt Diagnose-Zeilen im Textmodus aus und sammelt sie im JSON-Modus in `$diag`.
- Nach den Prüfungen: `if (-not $AsJson) { return }`, danach `Add-Measure` je Maßnahme und `ConvertTo-Json -Depth 6`.
- Arrays immer mit `.ToArray()` oder `@(...)` übergeben, damit `ConvertTo-Json` auch einelementige Listen als Array schreibt.
- `$ErrorActionPreference = 'SilentlyContinue'` bleibt, damit fehlende Geräte oder Rechte keine Ausgabe zerstören.

### 1a. `nbook-hx-stability/status.ps1` (schon umgebaut, prüfen)
Maßnahmen-Ids genau wie in `apply.ps1`: `CrashDump, AmdUpdateTasks, GpioDriver, SlateIndicator, Inpoutx64, NvmeApst,
RodeConnect, TdrDelay, NoIdleSleep`. Die Zeile „EC Wake Fix (anderer Ordner)“ ist eine `Info`-Zeile.
Regeln für `CanRevert` (schon so umgesetzt):

| Id | state.json-Schlüssel | revertierbar, wenn |
|---|---|---|
| CrashDump | `CrashDumpEnabled` | Wert ≠ 2 |
| AmdUpdateTasks | `AmdUpdateTasks` | ein Eintrag ≠ `Disabled` |
| GpioDriver | `GpioRemoved` | mindestens ein Eintrag, dessen `.Inf` existiert |
| SlateIndicator | `SlateIndicator` | `WasDisabled` ist false |
| Inpoutx64 | `Inpoutx64Start` | Wert ≠ 4 |
| NvmeApst | `NvmeApst` | ein Eintrag mit `ac` ≠ 0 oder `dc` ≠ 0 |
| RodeConnect | `RodeConnect` | `WasDisabled` ist false |
| TdrDelay | `TdrDelay` | `.TdrDelay` ≠ 60 |
| NoIdleSleep | `StandbyIdle` | Wert vorhanden und `ac` oder `dc` ≠ 0 |

`RebootPending`: `state.PendingReboot.<Id>` ist gleich der aktuellen Boot-Id (Format siehe Schritt 3).

### 1b. `nbook-hx-power-settings/status.ps1` umbauen
Gleiches Muster wie 1a: `param([switch]$AsJson)`, `Row/Head/Emit`, JSON am Ende. Zuordnung der vorhandenen Zeilen:

| Zeile | Art |
|---|---|
| `PlatformAoAcOverride` | Maßnahme `NoModernStandby` |
| `Bildschirm ausschalten nach` | Maßnahme `DisplayTimeout` |
| `Ruhezustand nach` | Maßnahme `HibernateIdle` |
| `Ruhezustand verfuegbar`, `Energie sparen nach (Stabilitaet)`, `Deckel zuklappen`, `Power-Taste` | Info |
| Block „Verfuegbare Standbyzustaende“ (Überschrift + Zeilen mit drei Leerzeichen davor) | `Emit` (Diagnose) |
| `Modern Standby (S0) verfuegbar` | Info |
| Block „Letzte Standby-Uebergaenge“ (Überschrift + Ereigniszeilen) | `Emit` (Diagnose) |

Die Leerzeile und Überschrift vor einem Diagnoseblock gehen ebenfalls über `Emit`, sonst ändert sich der Text.

**Sollwerte aus state.json:** Die Sollwerte für `DisplayTimeout` und `HibernateIdle` sind nicht mehr fest. Sie kommen aus
`state.Targets.VideoIdle` und `state.Targets.HibernateIdle` (jeweils `{ac, dc}` in Sekunden, wird in Schritt 3 geschrieben).
Fehlen sie, gelten die Standardwerte `VideoIdle = 180/180` und `HibernateIdle = 0/1800`. Dann ist der Text wie bisher.
Die Sollwert-Zeichenkette lautet `"Netz=$ac Akku=$dc"`.

State zuerst lesen, also **vor** den Row-Aufrufen (anders als in 1a, weil die Sollwerte gebraucht werden).

`Params` (Minuten, ganzzahlig, `[math]::Round(sek/60)`):
- `DisplayTimeout`: `@{ DisplayAcMinutes = ...; DisplayDcMinutes = ... }` aus dem Sollwert
- `HibernateIdle`: `@{ HibernateAcMinutes = ...; HibernateDcMinutes = ... }` aus dem Sollwert
- `NoModernStandby`: `@{}`

`CanRevert`:
- `NoModernStandby`: Schlüssel `PlatformAoAcOverride` vorhanden und `"$($v)" -ne '0'`. Ein gespeichertes `null` heißt
  „war nicht gesetzt“ und ist damit revertierbar.
- `DisplayTimeout`: Schlüssel `VideoIdle` vorhanden und nicht null, und `ac`/`dc` weichen vom Sollwert ab.
- `HibernateIdle`: Schlüssel `HibernateIdle` analog.

`Note`-Texte wie in 1a. `Present` ist bei allen drei `$true`. `Fix = 'power'`.

### 1c. Prüfen (Text unverändert, JSON gültig)
```powershell
$repo = '<Repo-Pfad>'
$tmp = Join-Path $env:TEMP 'nbookhx-verify'; New-Item -ItemType Directory -Force $tmp | Out-Null
foreach ($f in 'nbook-hx-stability','nbook-hx-power-settings') {
  git -C $repo -c safe.directory='*' show "HEAD:$f/status.ps1" | Set-Content "$tmp\old-$f.ps1" -Encoding ASCII
  powershell -NoProfile -ExecutionPolicy Bypass -File "$tmp\old-$f.ps1" | Set-Content "$tmp\old-$f.txt"
  powershell -NoProfile -ExecutionPolicy Bypass -File "$repo\$f\status.ps1" | Set-Content "$tmp\new-$f.txt"
  Compare-Object (Get-Content "$tmp\old-$f.txt") (Get-Content "$tmp\new-$f.txt")   # erwartet: keine Ausgabe
  $j = powershell -NoProfile -ExecutionPolicy Bypass -File "$repo\$f\status.ps1" -AsJson | Out-String | ConvertFrom-Json
  $j.Measures | Format-Table Id, Active, Present, CanRevert, RebootPending, Note
}
```
Erwartet: Bei `stability` gibt es 9 Measures, bei `power` 3. Die Ereigniszeilen (Zeitstempel) können sich zwischen zwei
Läufen ändern; ein Unterschied nur dort ist in Ordnung. Ohne Admin-Rechte fehlen einige Werte, das ist erwartet.

---

## 2. Neue Status-Skripte für die zwei Fixes ohne status.ps1

Beide in ASCII, mit Kopfkommentar wie die anderen, `param([switch]$AsJson)`, gleiches Muster wie 1a.

### 2a. `nbook-hx-ec-fan-wake/status.ps1` (neu)
Prüfzeilen:
1. `Row 'Aufgabe EC Wake Fix' <State oder 'nicht vorhanden'> 'Ready' 'EcWakeFix'`.
   Kleine Erweiterung von `Row`: Ein optionaler fünfter Parameter `[object]$ok = $null` überschreibt den Vergleich.
   Hier gilt `$ok = $t -and $t.State -ne 'Disabled'`, damit auch `Running` als ok zählt.
2. `Row 'Skript in C:\ProgramData\EcWakeFix' (Test-Path 'C:\ProgramData\EcWakeFix\ec-wake-fix.ps1') 'True' 'EcWakeFix'`
3. Info: `Row 'inpoutx64 (Voraussetzung)' <"Start=$n" oder 'nicht installiert'> 'Start=4'`.
   Grundlage ist `(Get-ItemProperty HKLM:\SYSTEM\CurrentControlSet\Services\inpoutx64).Start`. 4 ist richtig: Der Fix startet den Treiber nur kurz.
4. Diagnose: `Emit ''`, `Emit '== Letzte Protokollzeilen =='` und danach im Textmodus die letzten 20 Zeilen.
   Im JSON gehören die Logzeilen **nicht** in `Diagnostics`, sondern in `Log`:
   `Get-Content 'C:\ProgramData\EcWakeFix\ec-wake-fix.log' -Tail 30 -Encoding UTF8`.

Maßnahme `EcWakeFix`:
- `Present = (inpoutx64 installiert) -or (Aufgabe vorhanden)`.
- Ist inpoutx64 nicht installiert, lautet `Note` `'inpoutx64 nicht installiert (Voraussetzung, siehe README)'`.
- `CanRevert = Aufgabe vorhanden -or Ordner vorhanden`.
- `RebootPending = $false`, `Params = @{}`, `Fix = 'ec'`, `StateFile = $false`.

Hinweis: Ohne Admin-Rechte liefert `Get-ScheduledTask` für SYSTEM-Aufgaben eventuell nichts. Die App läuft immer als Admin.

### 2b. `nbook-hx-refresh-rate-power/status.ps1` (neu)
Prüfzeilen:
1. `$tasks = @(Get-ScheduledTask -TaskPath '\NbookHxRefreshRate\')`, `$on = @($tasks | ? { $_.State -ne 'Disabled' }).Count`
   und dann `Row 'Aufgaben in \NbookHxRefreshRate\' "$on von 5 aktiv" '5 von 5 aktiv' 'RefreshRate'`.
2. Sollwerte aus den Aufgabenargumenten von `$tasks[0].Actions[0].Arguments` lesen.
   Regex `-AcHz\s+(\S+)` und `-DcHz\s+(\d+)`, ohne Aufgaben gelten die Standardwerte `max` und `60`.
   Als Zeile: `Row 'Sollwerte' "Netz=$ac Akku=$dc Hz" "Netz=$ac Akku=$dc Hz" 'RefreshRate'` (immer ok).
3. Info `Stromquelle`: `Add-Type -AssemblyName System.Windows.Forms` und dann
   `[System.Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus`. `Online` = `Netz`, `Offline` = `Akku`,
   alles andere `unbekannt`. Ziel = Ist (immer ok).
4. Info `Bildwiederholrate (Grafikadapter)`: Grundlage ist `Get-CimInstance Win32_VideoController`,
   erster Eintrag mit `CurrentRefreshRate`. Anzeige `"$n Hz"`, Ziel ist der Sollwert für die aktuelle Stromquelle
   (bei `max` gilt jeder Wert als ok). Das ist nur ein Hinweis: Bei externem Monitor kann der Adapterwert vom Panel abweichen.
5. Log: `Join-Path $env:LOCALAPPDATA 'NbookHxRefreshRate\refresh-rate.log'`, letzte 30 Zeilen, im Text mit Überschrift wie bei 2a.

Maßnahme `RefreshRate`:
- `Present = $true`, `CanRevert = $tasks.Count -gt 0`.
- `Params = @{ AcHz = "$ac"; DcHz = [int]$dc }`.
- `RebootPending = $false`, `Fix = 'refresh'`, `StateFile = $false`.

Wichtig: `refresh-rate-power.ps1` **nicht** aufrufen (es schreibt ins Log und wartet bis 20 s).

### 2c. Prüfen
Beide Skripte mit und ohne `-AsJson` ausführen. Das JSON muss sich mit `ConvertFrom-Json` lesen lassen und genau eine Maßnahme enthalten.

---

## 3. apply/uninstall: Sollwerte und „Neustart ausstehend“ merken

Boot-Id überall gleich berechnen:
```powershell
$bootId = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString('yyyyMMddHHmmss')
```

### 3a. `nbook-hx-stability/apply.ps1` und `nbook-hx-power-settings/apply.ps1`
Nach `Write-State` und den anderen Helfern einfügen:
```powershell
# Loaded JSON gives PSCustomObject, values set in this run are hashtables; normalize to a hashtable.
function ConvertTo-Map($o) {
    if ($o -is [System.Collections.IDictionary]) { return $o }
    $m = @{}; if ($o) { $o.PSObject.Properties | ForEach-Object { $m[$_.Name] = $_.Value } }; return $m
}
function Set-StateMap([string]$group, [string]$key, $value) { $m = ConvertTo-Map $state[$group]; $m[$key] = $value; $state[$group] = $m }
$bootId = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString('yyyyMMddHHmmss')
```
Dann `Set-StateMap 'PendingReboot' '<Id>' $bootId` **nur** im Zweig, in dem wirklich geändert wurde, also im
`ShouldProcess`-Zweig und nicht bei „bereits aktiv“:
- stability: `CrashDump`, `GpioDriver` (nur wenn mindestens ein Treiber entfernt wurde), `SlateIndicator`, `TdrDelay`
- power: `NoModernStandby`

Zusätzlich in `power-settings/apply.ps1` in `Set-Timeout` den Sollwert merken, immer (auch wenn er schon passt):
`Set-StateMap 'Targets' $key @{ ac = $ac; dc = $dc }`. `$key` ist dort `VideoIdle` bzw. `HibernateIdle`.
`Write-State` schreibt bei `-WhatIf` ohnehin nichts.

### 3b. `nbook-hx-stability/uninstall.ps1` und `nbook-hx-power-settings/uninstall.ps1`
Diese Skripte schreiben state.json bisher nicht. Ergänze:
- Am Anfang `$pending = @()` und `$bootId` wie oben.
- In den Zweigen, die wirklich ändern: `$pending += '<Id>'`. Bei stability sind das CrashDump, GpioDriver (nach
  `pnputil /add-driver`), SlateIndicator und TdrDelay, bei power NoModernStandby (beide Zweige: entfernen und setzen).
- **Vor** dem `$RemoveState`-Block:
```powershell
if ($pending -and -not $WhatIfPreference -and -not $RemoveState) {
    $raw = Get-Content $stateFile -Raw | ConvertFrom-Json
    $map = @{}; if ($raw.PendingReboot) { $raw.PendingReboot.PSObject.Properties | ForEach-Object { $map[$_.Name] = $_.Value } }
    foreach ($id in $pending) { $map[$id] = $bootId }
    $raw | Add-Member -NotePropertyName PendingReboot -NotePropertyValue $map -Force
    $raw | ConvertTo-Json -Depth 6 | Set-Content -Path $stateFile -Encoding UTF8
}
```

### 3c. Prüfen
`apply.ps1 -WhatIf` ändert nichts und schreibt keinen Zustand. Mit dem PowerShell-Parser prüfen:
```powershell
foreach ($f in Get-ChildItem $repo -Recurse -Filter *.ps1) {
  $e = $null; [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$e)
  if ($e) { $f.FullName; $e | ForEach-Object { '  ' + $_.Message + ' @' + $_.Extent.StartLineNumber } }
}
```
Erwartet: keine Ausgabe.

---

## 4. Maßnahmen-Katalog (für die App)

Die App hält diesen Katalog als Datenstruktur. „Ein“ und „Aus“ sind Skript plus Argumente, relativ zum Repo-Ordner.

| Gruppe (Überschrift) | Id | Anzeigename | Ein | Aus | Neustart | Optional | Parameter |
|---|---|---|---|---|---|---|---|
| Lüfter nach dem Aufwachen | EcWakeFix | EC Wake Fix (Lüfterkurve nach Standby zurückholen) | `nbook-hx-ec-fan-wake\install.ps1` | `nbook-hx-ec-fan-wake\uninstall.ps1` | nein | nein | – |
| Bildwiederholrate | RefreshRate | 60 Hz auf Akku / volle Rate am Netz | `nbook-hx-refresh-rate-power\install.ps1 -AcHz {AcHz} -DcHz {DcHz}` | `…\uninstall.ps1` | nein | nein | AcHz (Text, `max` oder Zahl), DcHz (Zahl) |
| Energie | NoModernStandby | Modern Standby aus | `nbook-hx-power-settings\apply.ps1 -Measures NoModernStandby` | `…\uninstall.ps1 -Measures NoModernStandby` | ja | nein | – |
| Energie | DisplayTimeout | Bildschirm ausschalten nach | `…apply.ps1 -Measures DisplayTimeout -DisplayAcMinutes {} -DisplayDcMinutes {}` | `…uninstall.ps1 -Measures DisplayTimeout` | nein | nein | DisplayAcMinutes, DisplayDcMinutes |
| Energie | HibernateIdle | Ruhezustand nach | `…apply.ps1 -Measures HibernateIdle -HibernateAcMinutes {} -HibernateDcMinutes {}` | `…uninstall.ps1 -Measures HibernateIdle` | nein | nein | HibernateAcMinutes, HibernateDcMinutes |
| Stabilität | CrashDump | Kernel-Speicherabbild | `nbook-hx-stability\apply.ps1 -Measures CrashDump` | `…\uninstall.ps1 -Measures CrashDump` | ja | nein | – |
| Stabilität | AmdUpdateTasks | AMD-Update-Aufgaben aus | dito `-Measures AmdUpdateTasks` | dito | nein | nein | – |
| Stabilität | GpioDriver | AMD-GPIO-Treiber 2.2.0.136 behalten | dito | dito | ja | nein | – |
| Stabilität | SlateIndicator | Slate-Indikator (INT33D3) aus | dito | dito | ja | nein | – |
| Stabilität | Inpoutx64 | inpoutx64 dauerhaft deaktiviert | dito | dito | nein | nein | – |
| Stabilität (optional) | NvmeApst | NVMe-Energiesparzustände aus (laut Analyse nicht nötig) | dito | dito | nein | ja | – |
| Stabilität (optional) | RodeConnect | RODE Connect Virtual Audio aus | dito | dito | nein | ja | – |
| Stabilität (optional) | TdrDelay | GPU-Timeout 60 s (hier nicht wirksam) | dito | dito | ja | ja | – |
| Stabilität (optional) | NoIdleSleep | Kein Energiesparen nach Leerlauf | dito | dito | nein | ja | – |

Zuordnung Gruppe → Status-Skript: EC → `nbook-hx-ec-fan-wake\status.ps1`, Bildwiederholrate →
`nbook-hx-refresh-rate-power\status.ps1`, Energie → `nbook-hx-power-settings\status.ps1`, Stabilität (beide Gruppen) →
`nbook-hx-stability\status.ps1`.

Bestätigungsdialoge (`MessageBox` Ja/Nein, Icon Warning):
- **GpioDriver aus:** „Damit wird die neuere amdgpio2-Version wieder installiert. Mit ihr gab es den Bluescreen 0x133 beim
  Aufwachen (GPIO-Interrupt-Sturm). Wirklich fortfahren?“
- **Inpoutx64 aus:** „inpoutx64 ist ein bekannt angreifbarer Treiber. Der EC Wake Fix braucht ihn nicht dauerhaft aktiv.
  Starttyp trotzdem zurücksetzen?“
- **NoModernStandby ein:** „Ohne Modern Standby bleibt auf diesem Gerät nur der Ruhezustand (kein S3). Wirkt nach Neustart. Fortfahren?“
- **TdrDelay ein:** „Laut Analyse hilft das hier nicht gegen die GPU-Hänger. Trotzdem setzen?“

Kurzinfo als Tooltip am Namen, ein Satz je Maßnahme, aus den Kommentaren in `apply.ps1` bzw. den READMEs.
Beispiel CrashDump: „Kernel-Abbild statt Minidump, lesbar mit WinDbg.“

---

## 5. Die App: `nbook-hx-control/NbookHxControl.ps1`

### 5.1 Start und Rechte
- Kopfkommentar (Englisch): Zweck und Start.
- Prüfen, ob die App als Admin läuft. Wenn nicht, sich selbst erhöht neu starten und das aktuelle Fenster beenden:
  `Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`""`.
  Lehnt der Nutzer die UAC-Abfrage ab, gibt es eine Exception: abfangen und still beenden.
- `$RepoRoot = Split-Path -Parent $PSScriptRoot`.
- `Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase`.
- Fängt ein globales `trap` einen Fehler, zeigt die App ihn als MessageBox an, damit nichts unsichtbar abstürzt (das Fenster ist versteckt).

### 5.2 Fenster (XAML als Here-String, mit `[Windows.Markup.XamlReader]::Load` und `XmlNodeReader` laden)
- `Window`: Titel „Nbook HX Control“, 900×760, `MinWidth` 700, `WindowStartupLocation=CenterScreen`.
- Oben (DockPanel.Top) eine Leiste: Knopf `BtnRefresh` „Aktualisieren“, Knopf `BtnReboot` „Jetzt neu starten“
  (`Visibility=Collapsed`, orange), `TextBlock TxtStatus` (z. B. „Lese Status …“, „Bereit“, „Läuft: apply.ps1 …“).
- Mitte: `Grid` mit zwei Zeilen (`*` und `220`), dazwischen ein `GridSplitter`.
  - Zeile 0: `ScrollViewer` mit `StackPanel x:Name="PanelMeasures"`, das im Code gefüllt wird.
  - Zeile 1: `TabControl` mit drei `TabItem`: „Protokoll“ (`TxtLog`), „Diagnose“ (`TxtDiag`), „Logs der Fixes“ (`TxtFixLogs`).
    Jedes ist eine `TextBox` mit `IsReadOnly`, `FontFamily=Consolas`, `FontSize=12`, `VerticalScrollBarVisibility=Auto`,
    `HorizontalScrollBarVisibility=Auto` und `TextWrapping=NoWrap`.
- Elemente mit `$win.FindName('...')` holen.

### 5.3 Darstellung je Gruppe und Maßnahme (im Code gebaut, bei jedem Status-Update komplett neu)
- Je Gruppe eine `GroupBox`, `Header` = Gruppenname, `Margin 6`.
- Je Maßnahme ein `Grid` mit Spalten `[20][*][auto Parameter][auto Knöpfe]`:
  - Spalte 0: `Ellipse` 12×12 mit Farbe:
    `RebootPending` = Gelb `#E0A800` (Tooltip „Wirkt nach Neustart“), sonst `Active` = Grün `#2E9E44`,
    sonst bei `Present` = Grau `#9A9A9A`, ohne `Present` = Hellgrau `#D6D6D6`.
  - Spalte 1: `StackPanel` mit dem Anzeigenamen (fett, Tooltip = Kurzinfo) und darunter einer kleinen grauen Zeile
    (`FontSize 11`). Sie enthält die Details `Name: Current (Soll: Target)`, verbunden mit `"; "`, und die `Note`, falls sie nicht leer ist.
    Optionale Maßnahmen bekommen den Zusatz „(optional)“ hinter dem Namen.
  - Spalte 2: Hat die Maßnahme Parameter, für jeden ein kleines Label und eine `TextBox` (Breite 50).
    Vorbelegt aus `Params` im Status-JSON, die Beschriftungen sind „Netz min“/„Akku min“ bzw. „Netz Hz“/„Akku Hz“.
  - Spalte 3, Knöpfe:
    - `Present = false`: keine Knöpfe.
    - `Active = false`: „Einschalten“.
    - `Active = true`: „Ausschalten“. Er ist aktiv nur bei `CanRevert = true`, sonst `IsEnabled=false`.
      Weil Tooltips an deaktivierten Elementen nicht erscheinen, `ToolTipService.ShowOnDisabled=True` setzen; Tooltip = `Note`.
      Mit Parametern zusätzlich „Übernehmen“, der dasselbe macht wie Einschalten, nur mit den neuen Werten.
- Info-Zeilen (`Info` aus dem JSON) unten in der jeweiligen GroupBox als kleine Textzeilen: `OK`/`--`, Name, Ist, Soll.
  Bei der Stabilität-Gruppe nur in der ersten der beiden GroupBoxen.
- Fehlt ein Status-JSON oder lässt es sich nicht lesen, zeigt die GroupBox den Fehler rot an und keine Knöpfe.
- `BtnReboot` ist sichtbar, wenn irgendeine Maßnahme `RebootPending` hat.

Knöpfe als Closure verdrahten: `$btn.Add_Click({ Invoke-Measure $def 'on' $paramBoxes }.GetNewClosure())`.
Achtung: `GetNewClosure()` kopiert Variablen zum Zeitpunkt des Aufrufs. Funktionen und `$script:`-Variablen sind im
Closure nicht automatisch sichtbar. Deshalb die App-Funktionen als `$script:`-Scriptblocks ablegen oder die benötigten
Werte als lokale Variablen vor `GetNewClosure()` binden und in der Closure nur diese verwenden. Einfachste robuste Variante:
eine **globale** Funktion (`function global:Invoke-Measure`) und `$global:App` als Zustand-Hashtable.

### 5.4 Parameter prüfen (vor dem Start)
- Minuten: ganze Zahl ≥ 0 (`^\d+$`).
- `AcHz`: `max` oder ganze Zahl; `DcHz`: ganze Zahl > 0.
- Bei einem Fehler: MessageBox „Ungültiger Wert für …“ und nichts starten.

### 5.5 Skripte im Hintergrund ausführen (UI darf nicht hängen)
**Nicht** `Process.OutputDataReceived` mit PowerShell-Scriptblock-Handlern verwenden: Die Handler laufen auf einem
Threadpool-Thread ohne Runspace und lassen PowerShell abstürzen. Das Muster ist:

1. Gemeinsame Warteschlange: `$global:App.Queue = New-Object System.Collections.Concurrent.ConcurrentQueue[string]`.
2. Hintergrundarbeit mit `[powershell]::Create()` in eigener Runspace. Mit `AddScript($sb)` und `AddArgument(...)`
   anhängen und mit `BeginInvoke()` starten. Den Handle in `$global:App.Job = @{ PS = $ps; Handle = $h; OnDone = {...} }` ablegen.
3. Ein `System.Windows.Threading.DispatcherTimer` (200 ms) läuft auf dem UI-Thread:
   - Er holt alle Zeilen aus der Queue und hängt sie an `TxtLog` an (`AppendText`, danach `ScrollToEnd`).
   - Ist `Job.Handle.IsCompleted`, holt er `$res = Job.PS.EndInvoke(Job.Handle)`, ruft `& Job.OnDone $res` auf,
     macht `Dispose` und setzt `Job = $null`.
4. Solange ein Job läuft, sind alle Schalt-Knöpfe und `BtnRefresh` gesperrt (`PanelMeasures.IsEnabled = $false`).
   Ein Schließen des Fensters während eines Jobs wird abgefangen (`Add_Closing`: `$_.Cancel = $true` und Hinweis).

Kindprozess starten (Scriptblock in der Runspace, Parameter `$cmd`, `$queue`):
```powershell
param([string]$cmd, $queue)
$enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd))
$psi = New-Object System.Diagnostics.ProcessStartInfo 'powershell.exe', "-NoProfile -NonInteractive -ExecutionPolicy Bypass -OutputFormat Text -EncodedCommand $enc"
$psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
$psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
$psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
$p = [System.Diagnostics.Process]::Start($psi)
$errTask = $p.StandardError.ReadToEndAsync()          # read stderr in parallel to avoid a pipe deadlock
while ($null -ne ($line = $p.StandardOutput.ReadLine())) { if ($queue) { $queue.Enqueue($line) } else { $line } }
$p.WaitForExit()
foreach ($l in ($errTask.Result -split "`r?`n")) { if ($l -and $l -notmatch '^#< CLIXML') { if ($queue) { $queue.Enqueue("FEHLER: $l") } } }
"EXIT:$($p.ExitCode)"
```
Der Befehlstext `$cmd` für einen Kindprozess (Pfade mit einfachen Anführungszeichen, darin `'` verdoppeln):
```powershell
"[Console]::OutputEncoding = [Text.Encoding]::UTF8; `$ProgressPreference = 'SilentlyContinue'; & '$path' $argText"
```
`-EncodedCommand` umgeht alle Quoting-Probleme. Exit-Code ≠ 0 im Protokoll als „Fehlgeschlagen (Exit n)“ melden.

**Aktion** (`Invoke-Measure $def 'on'|'off' $paramBoxes`):
1. Gegebenenfalls Bestätigungsdialog (Abschnitt 4) zeigen, dann die Parameter prüfen.
2. Ins Protokoll schreiben: `"[HH:mm:ss] > <Skript> <Argumente>"`.
3. Job starten und danach (`OnDone`) „fertig“ protokollieren, dann automatisch den Status neu lesen.

**Status lesen** (`Update-Status`):
- Ein Job startet die vier `status.ps1 -AsJson` **parallel** als vier Kindprozesse. Dafür im Scriptblock alle vier
  Prozesse starten, danach je `ReadToEndAsync()` abwarten.
- Ergebnis ist eine Hashtable `fix → JSON-Text`. Hier ohne Queue arbeiten; stderr geht in das Ergebnis mit ein.
- In `OnDone` auf dem UI-Thread `ConvertFrom-Json` je Fix aufrufen (in `try/catch`), dann `PanelMeasures` neu aufbauen.
  Außerdem `TxtDiag` mit den `Diagnostics` aller Fixes füllen (je Fix eine Überschrift `== <Gruppe> ==`) und `TxtFixLogs`
  mit den `Log` von ec und refresh (Überschriften „EC Wake Fix (C:\ProgramData\EcWakeFix\ec-wake-fix.log)“ und
  „Bildwiederholrate (%LOCALAPPDATA%\NbookHxRefreshRate\refresh-rate.log)“).
- Beim Start der App automatisch einmal `Update-Status` aufrufen, und zwar im `Add_ContentRendered`-Handler, damit das Fenster schon sichtbar ist.

### 5.6 Neustart
`BtnReboot`: MessageBox „Jetzt neu starten? Nicht gespeicherte Arbeit geht verloren.“ (Ja/Nein). Bei Ja `shutdown.exe /r /t 0`.

### 5.7 Fenster anzeigen
`[void]$win.ShowDialog()`. `powershell.exe` 5.1 läuft standardmäßig im STA-Modus, das genügt.

### 5.8 `nbook-hx-control/start.cmd`
```bat
@echo off
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0NbookHxControl.ps1"
```
(Mit CRLF speichern; `.cmd` fällt nicht unter `.gitattributes`, deshalb CRLF selbst schreiben.)

### 5.9 Encoding der App
Nach dem Schreiben eine UTF-8-BOM voranstellen, falls das Werkzeug keine schreibt. Prüfen mit
`Format-Hex -Path ... | Select-Object -First 1`; die Datei muss mit `EF BB BF` beginnen. Ohne BOM zeigt PS 5.1 Umlaute falsch an.
Alternative ohne BOM: nur ASCII verwenden und Umlaute in XAML als `&#228;` usw. schreiben. Die BOM-Variante ist bevorzugt.

---

## 6. Dokumentation

### 6a. `nbook-hx-control/README.md` (Deutsch, LF)
Abschnitte:
- **Zweck:** eine Oberfläche für alle Fixes im Repo.
- **Start:** Doppelklick auf `start.cmd`, die UAC-Abfrage bestätigen. Empfehlung: Das Repo auf ein lokales Windows-Laufwerk
  klonen. Von `\\wsl.localhost\...` aus kann der erhöhte Prozess die Freigabe unter Umständen nicht lesen.
- **Bedienung:** Farben, Knöpfe, Parameter, Übernehmen, Tabs.
- **Was „Ausschalten“ bedeutet:** Beim Energie- und Stabilitäts-Fix wird der Originalwert aus `state.json`
  wiederhergestellt. War der Originalwert schon der Fix-Wert, ändert „Aus“ nichts und der Knopf ist gesperrt. Beim EC- und
  Refresh-Fix wird die Aufgabe entfernt.
- **Neustart ausstehend:** welche Maßnahmen das betrifft und wie es erkannt wird (Boot-Zeit in state.json).
- **Risiken:** GpioDriver aus, Inpoutx64 aus, NoModernStandby.
- **Technik:** Die App ruft nur die Skripte der einzelnen Fixes auf. Alle `status.ps1` haben `-AsJson`.

### 6b. Root-`README.md`
Eine Zeile in die Tabelle (ganz oben oder unten):
`| [nbook-hx-control](nbook-hx-control/) | Nbook HX (…) | Oberfläche zum Ein-/Ausschalten aller Fixes mit Statusanzeige |`

### 6c. READMEs der Fixes
In `nbook-hx-power-settings`, `nbook-hx-stability`, `nbook-hx-ec-fan-wake` und `nbook-hx-refresh-rate-power` je einen
Satz zum Status ergänzen. Er nennt `status.ps1 -AsJson` und den Verweis auf `../nbook-hx-control`. Für EC und Refresh
geht es um das neue `status.ps1`. Sonst nichts an den READMEs ändern.

---

## 7. Verifikation (in dieser Reihenfolge)

1. **Parser:** Das Skript aus 3c über alle `.ps1` laufen lassen. Erwartet: keine Fehler.
2. **Text unverändert:** Den Vergleich aus 1c für stability und power ausführen. Erwartet: keine Unterschiede, außer bei Ereignis-Zeitstempeln.
3. **JSON:** Alle vier `status.ps1 -AsJson` mit `ConvertFrom-Json` lesen. Erwartete Anzahl Measures: stability 9,
   power 3, ec 1, refresh 1, zusammen 14. Die Ids müssen genau dem Katalog in Abschnitt 4 entsprechen.
4. **App-Smoketest:** `NbookHxControl.ps1` bis vor `ShowDialog` laden: XAML parsen und alle `FindName`-Elemente auf `$null` prüfen.
   Dafür ein Schalter `-NoShow` in der App (Parameter `[switch]$NoShow`), der nach dem Aufbau beendet, ohne das Fenster zu zeigen.
   Er darf nicht selbst erhöhen; `-NoShow` überspringt die Selbst-Erhöhung.
5. **Auf dem Gerät des Nutzers (nicht selbst ausführen, sondern dem Nutzer als Checkliste nennen):**
   1. `start.cmd` → UAC → Die Status entsprechen der Ausgabe der vier `status.ps1`.
   2. NoIdleSleep aus und wieder ein: Die Farbe wechselt, `powercfg /qh SCHEME_CURRENT SUB_SLEEP STANDBYIDLE` passt.
   3. DisplayTimeout mit 5/5 min „Übernehmen“ → Status `Netz=300 Akku=300`, grün. Dann zurück auf 3/3.
   4. RefreshRate aus und ein mit `max`/60 → 5 Aufgaben in `\NbookHxRefreshRate\`.
   5. CrashDump: Ist der Originalwert schon 2, ist „Ausschalten“ gesperrt und die Note erscheint als Tooltip.
   6. GpioDriver „Ausschalten“ nur bis zum Bestätigungsdialog und dort **Nein**.

Keine Maßnahme selbst schalten. Alles in Punkt 5 ändert das System des Nutzers und bleibt ihm überlassen.

## 8. Abschluss
- Nicht committen, außer der Nutzer verlangt es. Wenn ja: ein Commit je Schritt 1–3 (Status/JSON) und ein Commit für die
  App und die Doku, Autor und Mail wie in Abschnitt 0.
- Dem Nutzer auf Deutsch berichten: was gebaut wurde, was geprüft wurde (Punkte 1–4 mit Ergebnis), was er auf dem Gerät
  testen muss (Punkt 5).
