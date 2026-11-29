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
3. **Einfrieren** (Maus steht, Dienste hängen) ohne besondere Last, danach Dateisystemfehler.
4. **Lüfter regeln nach dem Aufwachen nicht hoch** (Modern Standby und Ruhezustand), CPU bis 100 °C.
   Dafür gibt es einen eigenen Fix: [../nbook-hx-ec-fan-wake](../nbook-hx-ec-fan-wake/).
5. Nach einem Absturz einmal BitLocker-Wiederherstellung, weil das TPM nicht erreichbar war (Kaltstart half).

## Befunde
| Befund | Beleg | Bewertung |
|---|---|---|
| **GPU-Hänger** der Radeon 680M unter Vulkan-Rechenlast | 10 LiveKernelReports `WATCHDOG-*.dmp` (24.–26.11.), davon 3 ausgewertet: alle **0x141 VIDEO_ENGINE_TIMEOUT_DETECTED**, Modul `amdkmdag.sys` (Treiber 26.8.1 und 26.10.1), einer davon mit `TdrDelay = 60`. Die harten Resets folgen jeweils auf LM-Studio-Ladevorgänge mit GPU-Schichten, am Netz und auf Akku, mit/ohne CPU-Boost, bei 48–80 °C | **Hauptursache der harten Resets.** Hardware/Firmware von GPU bzw. SoC, nicht per Einstellung behebbar |
| **GPIO-Interrupt-Sturm** beim Aufwachen | Kernel-Abbild 26.11.: 0x133 (Arg1 = 1, kumulativ), Stack `ACPI` → `amdgpio2.sys` 2.2.0.137 → `msgpioclx` | Ursache des Bluescreens beim Aufwachen. Maßnahmen: GPIO-Treiber 2.2.0.136, Slate-Indikator aus |
| **SSD hängt > 30 s** | Storport 557 „IO took more than 30000 ms“ / 554 mehrfach seit 26.11. (78 Ereignisse in 7 Tagen); danach Registrierungs-Schreibfehler (Kernel-General 6) und NTFS 55 | Ursache des Einfrierens. SMART und Kurztest fehlerfrei, Temperatur nie über 90 °C. APST aus half nicht → **offen** (SSD-Firmware, Controller oder Plattform). Datensicherung, Dateisystemprüfung und ggf. SSD-Tausch |
| Lüfterregelung nach dem Aufwachen | EC friert Lüfterkurve ein | siehe [../nbook-hx-ec-fan-wake](../nbook-hx-ec-fan-wake/) |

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
| `NvmeApst` | nein | Versteckte Energieoptionen „Primary/Secondary NVMe Idle Timeout“ und „… Power State Transition Latency Tolerance“ = 0 | SSD-Hänger > 30 s, tiefe Zustände PS3/PS4 (bis 45 ms Aufwachzeit) des MAXIO-Controllers. Storport 557 trat danach weiter auf (28.11. 22:36, 29.11. 12:21–15:07) | **nicht wirksam** |
| `Inpoutx64` | ja | Treiberdienst `inpoutx64` auf *deaktiviert* | Bekannt verwundbarer Port-/Speicher-Treiber. Der EC Wake Fix startet ihn nur kurz selbst | wirksam (Sicherheit) |
| `RodeConnect` | nein | Virtuelles Audiogerät von RØDE Connect deaktivieren | Kernel-Audiotreiber von 2022, Verdacht bei Abstürzen im Meet-Call (nicht bestätigt). USB-Mikrofon funktioniert weiter | Test |
| `TdrDelay` | nein | `TdrDelay = TdrDdiDelay = 60` | Sollte zu lange GPU-Rechenaufträge zulassen. GPU-Hänger trat trotzdem auf, bei echtem Hänger friert das Bild bis 60 s ein | **nicht wirksam** |
| `NoIdleSleep` | nein | „Energie sparen nach“ = Nie | Weniger Standby-Übergänge. Ausschalten des Bildschirms führt trotzdem in den Modern Standby | Test |

**Workaround für die GPU-Hänger (manuell):** In LM Studio Modelle mit **0 GPU-Schichten** laden („GPU Offload“ = 0).
Damit gab es im ganzen Zeitraum keinen einzigen Absturz. Mit GPU-Schichten ist ein harter Reset jederzeit möglich.

### Getestet und verworfen
| Ansatz | Ergebnis |
|---|---|
| Grafiktreiber 26.8.1 (älter) und 26.10.1 WHQL | GPU-Hänger/Resets mit beiden Versionen → jetzt 26.10.1 |
| Chipsatz 8.09.28.1124 → 8.08.12.551 | Installation von 8.09 scheiterte dreimal am MicroPEP-Teil (Fehler 1308). 8.08.12.551 sauber, Abstürze blieben |
| CPU-Boost aus (max. Prozessorzustand 99 %) | Absturz trotzdem, zurück auf 100 % |
| PCIe-Verbindungszustand-Energieverwaltung und USB-Energiesparen aus | nicht gezielt getestet, auf Wunsch zurückgesetzt |
| TDR 60 s | GPU-Hänger 0x141 trotzdem (> 60 s) |
| SSD-Energiesparzustände (APST) aus | SSD-Hänger (Storport 557) traten weiter auf |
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

> Auf dem Analysegerät wurden die Maßnahmen von Hand gesetzt, bevor es diese Skripte gab. Ein späterer `apply.ps1`-Lauf
> speichert dort die bereits geänderten Werte als „Ausgangswerte“. Windows-Standard zum Zurücksetzen: `CrashDumpEnabled = 7`
> (automatisch), Aufgaben aktiviert, Slate-Indikator aktiviert, `inpoutx64` Start = 2, `TdrDelay`/`TdrDdiDelay` nicht gesetzt.
> GPIO 2.2.0.137 liegt dort nicht als Sicherung von `apply.ps1` vor, sondern kommt mit AMD Chipset 8.09.28.1124.

## Entfernen (als Administrator)
```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1                 # alles, was apply.ps1 geändert hat
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1 -Measures NvmeApst
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1 -RemoveState    # zusätzlich Ausgangswerte/Sicherungen löschen
```

## Checkliste nach einer Windows-Neuinstallation
1. **BitLocker-Wiederherstellungsschlüssel** sichern (Microsoft-Konto oder `manage-bde -protectors -get C: -Type RecoveryPassword`)
   und getrennt vom Gerät aufbewahren. TPM-Störungen nach Abstürzen sind vorgekommen.
2. **AMD Chipset Software 8.08.12.551** installieren
   (`https://drivers.amd.com/drivers/AMD_Chipset_Software_8.08.12.551.exe`, Seite „Previous Versions“ für Ryzen/Athlon Mobile).
   Der Installer im Fenster starten, nicht mit `/S` (sonst lädt der AMD Install Manager die neueste Version nach).
3. **AMD Software Adrenalin 26.10.1 WHQL** installieren
   (`https://drivers.amd.com/drivers/whql-amd-software-adrenalin-edition-26.10.1-win11-a.exe`).
   In AMD Software: Einstellungen → System → Updates auf *manuell*, „Treiber & Software herunterladen“ aus,
   „AMD User Experience Program“ aus.
4. `apply.ps1` ausführen, neu starten, `status.ps1` prüfen. Jede spätere AMD-Installation schaltet die Update-Aufgaben
   wieder ein → `apply.ps1 -Measures AmdUpdateTasks` erneut ausführen.
5. [../nbook-hx-ec-fan-wake](../nbook-hx-ec-fan-wake/) installieren (Lüfter nach dem Aufwachen), optional
   [../nbook-hx-refresh-rate-power](../nbook-hx-refresh-rate-power/).
6. Optional für Gruppenrichtlinie (Pro): *Computerkonfiguration → Administrative Vorlagen → Windows-Komponenten → Windows Update →
   Updates verwalten, die von Windows Update angeboten werden → „Keine Treiber in Windows-Qualitätsupdates einschließen“*,
   damit Windows Update nicht wieder `amdgpio2` 2.2.0.137 oder andere Chipsatztreiber einspielt.
7. Diagnosewerkzeuge bei Bedarf: `winget install Microsoft.WinDbg`, `winget install smartmontools.smartmontools`,
   HWiNFO64 (Sensoren mit Logging in CSV).
8. LM Studio: GPU-Schichten auf 0 (siehe Workaround).

## Analysewerkzeuge (`analysis/tools`)
| Skript | Zweck |
|---|---|
| `crash-timeline.ps1` | Unerwartete Neustarts mit Bugcheck-Code, Bluescreens, Abbilder, GPU-Watchdog-Berichte, SSD-Hänger (Storport 554/557), NTFS-/Registrierungsfehler, Standby-Übergänge |
| `hwinfo-tail.ps1` | Letzte Messwerte und Maxima eines HWiNFO-CSV-Logs (Temperaturen, Leistung, Drosselung, Akku) |
| `lmstudio-gpu-loads.ps1` | LM-Studio-Ladevorgänge mit GPU-Schichten und Kontext aus `main.log`, zum Abgleich mit Absturzzeiten |
| `analyze-dump.ps1` | WinDbg-Auswertung eines Abbilds; bei 0x141/0x116/0x117 Auflösung des verantwortlichen Treibers über Arg2 |

SSD-Zustand: `smartctl -x /dev/sda` und Kurztest `smartctl -t short /dev/sda`, Ergebnis mit `smartctl -l selftest /dev/sda` (als Administrator).

## Risiken
- `GpioDriver` und `SlateIndicator` greifen in Chipsatz-Geräte ein. Nach dem Neustart Tastatur und Touchpad prüfen.
  Falls Windows nicht startet: abgesicherter Modus über die Windows-Wiederherstellung, dann `uninstall.ps1` bzw.
  im Geräte-Manager „GPIO-Laptop/Slate-Indikatortreiber“ wieder aktivieren.
- `NvmeApst` (optional) erhöht den Stromverbrauch der SSD im Leerlauf etwas (kürzere Akkulaufzeit).
- Die SSD-Hänger sind nicht behoben. Wichtige Daten regelmäßig sichern; NTFS meldete am 28.11. eine Beschädigung auf C:
  (`chkdsk C: /scan`, bei Bedarf `chkdsk C: /f` mit Neustart).
- `uninstall.ps1` stellt nur Werte wieder her, die `apply.ps1` auf diesem Gerät gespeichert hat.
- Die GPU-Hänger behebt keine dieser Maßnahmen. Bei LM Studio mit GPU-Schichten bleiben harte Resets möglich (Datenverlust).
- Nur für dieses Gerät mit diesem BIOS und diesen Treiberständen getestet.
