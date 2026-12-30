# Nbook HX: Abstürze, Einfrieren und Bluescreens (Stabilitätsmaßnahmen)

## Gerät
- Notebook „Nbook HX“, Platine **EM_APX938_V2.0**, BIOS **AMI ARB938_V00.26NE2** (18.12.2024, kein Update verfügbar)
- AMD Ryzen 9 6900HX / Radeon 680M (gemeinsamer Arbeitsspeicher), 2 × 16 GB DDR5
- NVMe-SSD „1TB SSD“ mit MAXIO-Controller (PCI-ID 0x1e4b), Firmware SN13126
- Windows 11 Pro 26H2 (Build 26300.9974), Modern Standby (kein S3), VBS/HVCI und BitLocker (TPM) aktiv, Secure Boot aus
- Originalnetzteil 100 W

## Symptome (14.–29.11.2026)
1. **Harte Resets ohne Bluescreen** (Kernel-Power 41, Bugcheck 0) unter GPU-Last: Google Meet, vor allem LM Studio mit
   GPU-Schichten (Vulkan, llama.cpp). Kein Speicherabbild.
2. **Bluescreens 0x133 DPC_WATCHDOG_VIOLATION**, einmal beim Aufwachen aus dem Modern Standby, außerdem 0x20001 HYPERVISOR_ERROR.
3. **Einfrieren** (Maus steht, Dienste hängen) kurz nach einem harten Reset, danach Dateisystemfehler.
4. **Lüfter regeln nach dem Aufwachen nicht hoch** (Modern Standby und Ruhezustand), CPU bis 100 °C.
   Dafür gibt es einen eigenen Fix: [../nbook-hx-ec-fan-wake](../nbook-hx-ec-fan-wake/).
5. Nach einem Absturz einmal BitLocker-Wiederherstellung, weil das TPM nicht erreichbar war (Kaltstart half).

## Befunde
| Befund | Beleg | Bewertung |
|---|---|---|
| **GPU-Hänger** der Radeon 680M unter Vulkan-Rechenlast | 10 LiveKernelReports `WATCHDOG-*.dmp` (24.–26.11.), davon 3 ausgewertet: alle **0x141 VIDEO_ENGINE_TIMEOUT_DETECTED**, Modul `amdkmdag.sys` (Treiber 26.8.1 und 26.10.1), einer davon mit `TdrDelay = 60`. Die harten Resets folgen jeweils auf LM-Studio-Ladevorgänge mit GPU-Schichten, am Netz und auf Akku, mit/ohne CPU-Boost, bei 48–80 °C | **Hauptursache der harten Resets.** Hardware/Firmware von GPU bzw. SoC, nicht per Einstellung behebbar |
| **GPIO-Interrupt-Sturm** beim Aufwachen | Kernel-Abbild 26.11.: 0x133 (Arg1 = 1, kumulativ), Stack `ACPI` → `amdgpio2.sys` 2.2.0.137 → `msgpioclx` | Ursache des Bluescreens beim Aufwachen. Maßnahmen: GPIO-Treiber 2.2.0.136, Slate-Indikator aus |
| ~~SSD hängt > 30 s~~ | Storport 557 „IO took more than 30000 ms“ / 554 mehrfach | **Überholt (29.11.):** `RequestDuration_ms = 0`, die angebliche Wartezeit entspricht in 25 von 34 Fällen exakt der Zeit seit dem Aufwachen (bis 20,6 h) → Messartefakt nach Ruhezustand/Standby, kein SSD-Hänger. SMART und Kurztest fehlerfrei. Details: [analysis/SSD-Haenger.md](analysis/SSD-Haenger.md) |
| Einfrieren 28.11. 19:35 | Dienste hängen, Registrierungs-Schreibfehler (Kernel-General 6), NTFS 55, 4 min nach einem harten Reset | Ursache offen, wahrscheinlich Folge des harten Resets. `chkdsk C: /scan` am 11.12. ohne Probleme |
| Lüfterregelung nach dem Aufwachen | EC friert Lüfterkurve ein | siehe [../nbook-hx-ec-fan-wake](../nbook-hx-ec-fan-wake/) |
| **Einfrieren beim Anschließen eines USB-C-Hubs mit externem Monitor** | 25.12.: Live-Abbild **0x193 VIDEO_DXGKRNL_LIVEDUMP** (Grund 0x810), danach harter Neustart. Nach dem Neustart läuft der Hub normal | GPU hängt auch beim Wechsel der Anzeigekonfiguration, nicht nur unter Rechenlast. Hub/Monitor nur bei ausgeschaltetem oder schlafendem Rechner anschließen. Details: [analysis/USB-C-Hub.md](analysis/USB-C-Hub.md) |
| WLAN hängt nach dem Aufwachen | 04.12.: NDIS-Watchdog 0x15E (Miniport-OID hängt), ~1 min ohne Netz; Wi-Fi-Direct-Adapter scheitert beim Aufwachen (NDIS 10317); korrigierte PCIe-Fehler am WLAN-Port (WHEA 17) | Treiberproblem des Realtek 8821CE beim Aufwachen, kein Absturz. Wi-Fi Direct deaktiviert. Details: [analysis/WLAN.md](analysis/WLAN.md) |
| Audio-Abstürze und Bluescreen 0x7E | 10.12.: 15 Programmabstürze in `wdmaud.drv` nach zweimaligem Aufwachen, danach 0x7E beim Herunterfahren (NTFS leert ein Volume, ungültiger Zeiger). KB5135566 wartete auf den Neustart | Bisher einmalig, Verursacher nicht bestimmbar; vermutlich Folge des halb eingespielten Updates (nicht belegt) |

Ausgeschlossen bzw. unwahrscheinlich: Netzteil (Absturz auch auf Akku), Überhitzung (Abstürze bei 48–80 °C), CPU-Boost,
Grafiktreiberversion, voller Arbeitsspeicher, defekte SSD, defekter Arbeitsspeicher (Windows-Speicherdiagnose „Erweitert“: ein vollständiger
Durchlauf und 21 % des zweiten ohne Fehler), Windows-Vorabversion (26H2 ist ein reguläres Release).

Vollständiges Protokoll mit allen Messwerten: [analysis/Absturzanalyse.md](analysis/Absturzanalyse.md).

## Maßnahmen
Status: **wirksam** = Ursache belegt und behoben · **Test** = plausibel, Wirkung noch offen · **nicht wirksam** = getestet, hilft nicht.

| Maßnahme (`-Measures`) | Standard | Was | Warum | Status |
|---|---|---|---|---|
| `CrashDump` | ja | `CrashDumpEnabled = 2` (Kernel-Speicherabbild) | Das vollständige Abbild passt nicht in die 24-GB-Auslagerungsdatei (volmgr 49). Das Kernel-Abbild hat den GPIO-Befund geliefert | wirksam (Diagnose) |
| `AmdUpdateTasks` | ja | Aufgaben „AMD Install Manager - Check For Updates“ und „AMDInstallLauncher“ deaktivieren | „Check For Updates“ hat am 18.11. den Chipsatz 8.09.28.1124 nachinstalliert (MicroPEP-Fehler 1308). „AMDInstallLauncher“ wird von AMD Software bei jedem Aufwachen neu angelegt, hat keinen Auslöser und ist harmlos | wirksam |
| `GpioDriver` | ja | AMD-GPIO-Treiber **2.2.0.136** behalten, neuere `amdgpio2`-Pakete sichern und aus dem Treiberspeicher entfernen | 0x133 beim Aufwachen im GPIO-Pfad mit 2.2.0.137 | Test |
| `SlateIndicator` | ja | „GPIO-Laptop/Slate-Indikatortreiber“ (`ACPI\INT33D3`) mit `pnputil /disable-device /force` deaktivieren | Hängt am GPIO-Controller, löste Sitzungswechsel „InputAccelerometer“ aus. Kein automatischer Tablet-Modus mehr | Test |
| `NvmeApst` | nein | Versteckte Energieoptionen „Primary/Secondary NVMe Idle Timeout“ und „… Power State Transition Latency Tolerance“ = 0 | Gedacht gegen vermutete SSD-Hänger. APST ist danach laut Get Features 0x0C wirklich aus, Storport 557 kam trotzdem, weil es ein Messartefakt ist | **nicht nötig** |
| `Inpoutx64` | ja | Treiberdienst `inpoutx64` auf *deaktiviert* | Bekannt verwundbarer Port-/Speicher-Treiber. Der EC Wake Fix und die Live-Anzeige der Lüfter nutzen inzwischen PawnIO und brauchen ihn nicht mehr | wirksam (Sicherheit) |
| `RodeConnect` | nein | Virtuelles Audiogerät von RØDE Connect deaktivieren | Kernel-Audiotreiber von 2022, Verdacht bei Abstürzen im Meet-Call (nicht bestätigt). USB-Mikrofon funktioniert weiter | Test |
| `TdrDelay` | nein | `TdrDelay = TdrDdiDelay = 60` | Sollte zu lange GPU-Rechenaufträge zulassen. GPU-Hänger trat trotzdem auf, bei echtem Hänger friert das Bild bis 60 s ein | **nicht wirksam** |
| `NoIdleSleep` | nein | „Energie sparen nach“ = Nie | Weniger Standby-Übergänge. Ausschalten des Bildschirms führt trotzdem in den Modern Standby, dagegen hilft [../nbook-hx-power-settings](../nbook-hx-power-settings/) | Test |

**Workaround für die GPU-Hänger (manuell):** In LM Studio Modelle mit **0 GPU-Schichten** laden („GPU Offload“ = 0).
Damit gab es im ganzen Zeitraum keinen einzigen Absturz. Mit GPU-Schichten ist ein harter Reset jederzeit möglich.

### Getestet und verworfen
| Ansatz | Ergebnis |
|---|---|
| Grafiktreiber 26.8.1 (älter) und 26.10.1 WHQL | GPU-Hänger/Resets mit beiden Versionen. Seit 28.12. 26.12.1 WHQL |
| Chipsatz 8.09.28.1124 → 8.08.12.551 | Installation von 8.09 scheiterte dreimal am MicroPEP-Teil (Fehler 1308). 8.08.12.551 sauber, Abstürze blieben |
| Chipsatz 8.11.26.148 (28.12.) | Zuerst wieder Fehler 1308/1603. **Ursache:** alter MSI-Eintrag „AMD MicroPEP Driver 1.0.46.0“, dessen Quelldatei `amdmicropep.sy_` fehlt. Nach dem Entfernen des Eintrags ohne 1308/1603, PPM einzeln nachinstalliert (siehe [Chipsatz-Installation](#chipsatz-installation-fehler-13081603-umgehen)) |
| CPU-Boost aus (max. Prozessorzustand 99 %) | Absturz trotzdem, zurück auf 100 % |
| PCIe-Verbindungszustand-Energieverwaltung und USB-Energiesparen aus | nicht gezielt getestet, auf Wunsch zurückgesetzt |
| TDR 60 s | GPU-Hänger 0x141 trotzdem (> 60 s) |
| SSD-Energiesparzustände (APST) aus | Storport 557 trat weiter auf, war aber ohnehin ein Messartefakt nach dem Aufwachen |
| Akkubetrieb statt Netzteil | Absturz 2–6 s nach Lastbeginn → Netzteil ausgeschlossen |
| Windows-Energiemodus umschalten nach dem Aufwachen | Lüfter liefen nicht wieder an |

## Installation (als Administrator, Windows PowerShell 5.1)
```powershell
powershell -ExecutionPolicy Bypass -File .\apply.ps1 -WhatIf     # nur anzeigen
powershell -ExecutionPolicy Bypass -File .\apply.ps1             # Standard-Maßnahmen
powershell -ExecutionPolicy Bypass -File .\apply.ps1 -Measures RodeConnect,NoIdleSleep   # optionale einzeln
powershell -ExecutionPolicy Bypass -File .\status.ps1            # prüfen (nur lesend)
```
`apply.ps1` ist idempotent und merkt sich beim ersten Lauf die Ausgangswerte in
`C:\ProgramData\NbookHxStability\state.json`. Entfernte GPIO-Treiberpakete werden vorher nach
`C:\ProgramData\NbookHxStability\driver-backup\` exportiert. Danach **neu starten**.
`status.ps1 -AsJson` liefert den Status maschinenlesbar; die Oberfläche [../nbook-hx-control](../nbook-hx-control/) nutzt das.

> Auf dem Analysegerät wurden die Maßnahmen von Hand gesetzt, bevor es diese Skripte gab. Ein späterer `apply.ps1`-Lauf
> speichert dort die bereits geänderten Werte als „Ausgangswerte“. Windows-Standard zum Zurücksetzen: `CrashDumpEnabled = 7`
> (automatisch), Aufgaben aktiviert, Slate-Indikator aktiviert, `inpoutx64` Start = 2, `TdrDelay`/`TdrDdiDelay` nicht gesetzt.
> GPIO 2.2.0.137 kommt mit AMD Chipset 8.09.28.1124 und 8.11.26.148; seit 28.12. liegt sie als Sicherung von `apply.ps1` vor.

## Chipsatz-Installation: Fehler 1308/1603 umgehen
Die AMD Chipset Software 8.09.28.1124 und 8.11.26.148 brechen ab, wenn noch das alte MSI-Produkt
**„AMD MicroPEP Driver 1.0.46.0“** (aus einer Chipsatz-Installation vom Dezember 2025) registriert ist:

```
Product: AMD MicroPEP Driver -- Error 1308.Source file not found:
C:\AMD\Chipset_Software\Packages\IODriver\MicroPEP\MicroPEP Driver\W11x64\amdmicropep.sy_
Product: AMD_Chipset_Drivers -- Installation operation failed.   (MSI 1603)
```

Der Installer versucht, dieses alte Produkt neu einzurichten, und sucht dafür die komprimierte Datei `amdmicropep.sy_`,
die das neue Paket nicht mehr enthält (dort liegt nur `amdmicropep.sys`). Die Zusammenfassung
`C:\AMD\Chipset_Software\Logs\AMD_Chipset_Software_Install_Summary.txt` zeigt dann „Fail“ für I2C, PPM, USB4 CM und GPIO,
obwohl einzelne Gerätetreiber schon im Treiberspeicher angekommen sind.

**Umgehung (als Administrator, getestet am 28.12.2026):**
```powershell
# 1. Alten MicroPEP-Eintrag finden und entfernen (das MicroPEP-Gerät behält seinen Treiber)
$e = Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' |
     Where-Object { $_.DisplayName -eq 'AMD MicroPEP Driver' -and $_.DisplayVersion -eq '1.0.46.0' }
$e | Select-Object DisplayName, DisplayVersion, PSChildName     # auf dem Testgerät {C36029EB-19FF-4462-A283-03B41BE9EFA4}
Start-Process msiexec.exe -ArgumentList "/x $($e.PSChildName) /qn /norestart" -Wait
# 2. Neu starten (sonst bricht der Chipsatz-Installer früh ohne Meldung im Protokoll ab)
# 3. Chipsatz-Installer im Fenster erneut starten
```
Ergebnis: alle Teilprodukte „completed successfully“, Eintrag „AMD_Chipset_Drivers 8.11.26.148“ erfolgreich.
In der Zusammenfassung bleiben „Fail“ für **PPM Provisioning** und **AMD USB4 CM**, obwohl das MSI dort Erfolg meldet
(siehe die beiden nächsten Abschnitte).
Danach `apply.ps1 -Measures GpioDriver,AmdUpdateTasks` und neu starten.

### „Fail“ bei PPM Provisioning: Treiber einzeln installieren
Der Installer kopiert `AmdPpkgEvents.man` nicht von `Packages` nach `Binaries`. Windows bricht den Treiberimport deshalb ab
(`setupapi.dev.log`, Fehler 2), und das Gerät „AMD Provisioning Packages“ (`ACPI\AMDI0052`) bleibt bei 8.0.0.53:

```
!!!  cpy: Failed to copy file 'C:\AMD\Chipset_Software\Binaries\PPM Provisioning File Driver\W11x64\AmdPpkgEvents.man' ...
!!!  dvs: Failed to import driver packages under '...\AmdPpkg.inf'. Error = 0x00000002
```

Wahrscheinliche Ursache: Das registrierte MSI 8.0.0.59 und das neue 8.0.0.66 haben denselben ProductCode
`{3665A5DE-D07C-46D7-9207-713E8E9FEF32}`. Windows Installer richtet das alte Produkt neu ein, statt es zu aktualisieren, und lässt
die neue Datei aus.

**Umgehung (als Administrator, getestet am 30.12.2026):** aus dem vollständigen Ordner `Packages` installieren.
```powershell
pnputil /add-driver "C:\AMD\Chipset_Software\Packages\IODriver\PPMPF\PPM Provisioning File Driver\W11x64\AmdPpkg.inf" /install
```
Ergebnis: Gerät läuft mit **8.0.0.66** ohne Fehler, kein Neustart nötig. Ältere Versionen bleiben im Treiberspeicher (Rückweg über
Geräte-Manager → Treiber aktualisieren → aus einer Liste auswählen). Der Treiber liefert nur Energieprofile für Prozessor und NVMe,
eine Wirkung auf die Abstürze ist nicht zu erwarten.

### „Fail“ bei AMD USB4 CM: nicht erzwingen
Die USB4-Host-Router (`PCI\VEN_1022&DEV_162E` und `DEV_162F`) melden als erste Hardware-ID `PCI\USB4_MS_CM` und laufen fehlerfrei mit dem
Microsoft-Treiber (`usb4hostrouter.inf`). Das setupapi-Protokoll zeigt keinen Installationsversuch von `amdusb4cm.inf`. Das „Fail“ ist
daher sehr wahrscheinlich harmlos (Bestätigung von AMD steht aus). Den AMD-Treiber nicht von Hand installieren, das könnte USB-C stören.

## Entfernen (als Administrator)
```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1                 # alles, was apply.ps1 geändert hat
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1 -Measures NvmeApst
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1 -RemoveState    # zusätzlich Ausgangswerte/Sicherungen löschen
```

## Checkliste nach einer Windows-Neuinstallation
1. **BitLocker-Wiederherstellungsschlüssel** sichern (Microsoft-Konto oder `manage-bde -protectors -get C: -Type RecoveryPassword`)
   und getrennt vom Gerät aufbewahren. TPM-Störungen nach Abstürzen sind vorgekommen.
2. **AMD Chipset Software 8.11.26.148** installieren
   (`https://drivers.amd.com/drivers/amd_chipset_software_8.11.26.148.exe`, Seite für Ryzen/Athlon Mobile).
   Den Installer im Fenster starten, nicht mit `/S` (sonst lädt der AMD Install Manager die neueste Version nach).
   Bricht er mit Fehler 1308/1603 bei MicroPEP ab: [Chipsatz-Installation](#chipsatz-installation-fehler-13081603-umgehen).
   Meldet die Zusammenfassung „Fail“ bei PPM: [PPM einzeln installieren](#fail-bei-ppm-provisioning-treiber-einzeln-installieren).
   Danach `apply.ps1 -Measures GpioDriver` (GPIO zurück auf 2.2.0.136). Bewährte Ausweichversion: 8.08.12.551.
3. **AMD Software Adrenalin 26.12.1 WHQL** installieren
   (`https://drivers.amd.com/drivers/whql-amd-software-adrenalin-edition-26.12.1-win11-a.exe`, Stand 28.12.2026;
   26.10.1 WHQL war bis dahin im Einsatz).
   In AMD Software: Einstellungen → System → Updates auf *manuell*, „Treiber & Software herunterladen“ aus,
   „AMD User Experience Program“ aus.
4. `apply.ps1` ausführen, neu starten, `status.ps1` prüfen. Jede spätere AMD-Installation schaltet die Update-Aufgaben
   wieder ein → `apply.ps1 -Measures AmdUpdateTasks` erneut ausführen.
5. [../nbook-hx-ec-fan-wake](../nbook-hx-ec-fan-wake/) installieren (Lüfter nach dem Aufwachen), optional
   [../nbook-hx-refresh-rate-power](../nbook-hx-refresh-rate-power/) und [../nbook-hx-power-settings](../nbook-hx-power-settings/)
   (Bildschirm aus ohne Standby, Neustart nötig).
6. Optional für Gruppenrichtlinie (Pro): *Computerkonfiguration → Administrative Vorlagen → Windows-Komponenten → Windows Update →
   Updates verwalten, die von Windows Update angeboten werden → „Keine Treiber in Windows-Qualitätsupdates einschließen“*,
   damit Windows Update nicht wieder `amdgpio2` 2.2.0.137 oder andere Chipsatztreiber einspielt.
7. Diagnosewerkzeuge bei Bedarf: `winget install Microsoft.WinDbg`, `winget install smartmontools.smartmontools`,
   HWiNFO64 (Sensoren mit Logging in CSV).
8. LM Studio: GPU-Schichten auf 0 (siehe Workaround).
9. USB-C-Hub bzw. externen Monitor nicht im laufenden Betrieb anschließen, sondern vor dem Start oder im Ruhezustand
   (siehe [analysis/USB-C-Hub.md](analysis/USB-C-Hub.md)).
10. Optional: „Microsoft Wi-Fi Direct Virtual Adapter“ im Geräte-Manager deaktivieren, wenn Hotspot/Miracast nicht gebraucht werden
   (siehe [analysis/WLAN.md](analysis/WLAN.md)).

## Analysewerkzeuge (`analysis/tools`)
| Skript | Zweck |
|---|---|
| `crash-timeline.ps1` | Unerwartete Neustarts mit Bugcheck-Code, Bluescreens, Abbilder, GPU-Watchdog-Berichte, SSD-Hänger (Storport 554/557), NTFS-/Registrierungsfehler, Standby-Übergänge |
| `hwinfo-tail.ps1` | Letzte Messwerte und Maxima eines HWiNFO-CSV-Logs (Temperaturen, Leistung, Drosselung, Akku) |
| `lmstudio-gpu-loads.ps1` | LM-Studio-Ladevorgänge mit GPU-Schichten und Kontext aus `main.log`, zum Abgleich mit Absturzzeiten |
| `analyze-dump.ps1` | WinDbg-Auswertung eines Abbilds; bei 0x141/0x116/0x117 Auflösung des verantwortlichen Treibers über Arg2 |
| `nvme-power-state.ps1` | Fragt die SSD direkt ab (NVMe Get Features): APST an/aus und aktueller Energiezustand |
| `storport-wait-vs-resume.ps1` | Prüft Storport-557-Meldungen gegen das letzte Aufwachen und markiert Messartefakte |

SSD-Zustand: `smartctl -x /dev/sda` und Kurztest `smartctl -t short /dev/sda`, Ergebnis mit `smartctl -l selftest /dev/sda` (als Administrator).

## Risiken
- `GpioDriver` und `SlateIndicator` greifen in Chipsatz-Geräte ein. Nach dem Neustart Tastatur und Touchpad prüfen.
  Falls Windows nicht startet: abgesicherter Modus über die Windows-Wiederherstellung, dann `uninstall.ps1` bzw.
  im Geräte-Manager „GPIO-Laptop/Slate-Indikatortreiber“ wieder aktivieren.
- `NvmeApst` (optional) erhöht den Stromverbrauch der SSD im Leerlauf etwas (kürzere Akkulaufzeit).
- Harte Resets können das Dateisystem beschädigen. NTFS meldete am 28.11. eine Beschädigung auf C:
  (`chkdsk C: /scan`, bei Bedarf `chkdsk C: /f` mit Neustart). Wichtige Daten regelmäßig sichern.
- `uninstall.ps1` stellt nur Werte wieder her, die `apply.ps1` auf diesem Gerät gespeichert hat.
- Die GPU-Hänger behebt keine dieser Maßnahmen. Bei LM Studio mit GPU-Schichten bleiben harte Resets möglich (Datenverlust).
- Nur für dieses Gerät mit diesem BIOS und diesen Treiberständen getestet.
