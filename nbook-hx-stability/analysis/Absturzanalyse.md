> Arbeitsprotokoll der Absturzanalyse vom 18.11. bis 29.11.2026, chronologisch fortgeschrieben. Spätere Nachträge
> korrigieren teils frühere Einschätzungen (z. B. Windows-Version, SSD-Temperatur, AMDInstallLauncher). Zusammenfassung: [../README.md](../README.md).

# Absturzanalyse Nbook HX (Ryzen 9 6900HX) – Stand 18.11.2026

## System
- Nbook HX, Board EM_APX938_V2.0, BIOS ARB938_V00.26NE2 vom 18.12.2024
- CPU/GPU: Ryzen 9 6900HX, Radeon 680M (Treiber 32.0.21045.16010 vom 16.10.2026)
- Windows 11, Dump meldet Build 10.0.26100.9974
- RAM: 2 x 16 GB (5600 MT/s, läuft mit 4800), davon ca. 23,7 GB für Windows sichtbar
- SSD: 1 TB NVMe, Zustand "Healthy" (Detailwerte ohne Adminrechte nicht lesbar)

## Abstürze
| Datum | Art |
|---|---|
| 25.05., 28.05., 03.06.2026 | Bluescreens (Minidumps vorhanden, nicht ausgewertet) |
| 14.11.2026 20:32 | 0x20001 HYPERVISOR_ERROR (Param 0x32); Dump-Erstellung meldete zusätzlich einen Fehler |
| 16.11.2026 14:00 | harter Absturz ohne Bluescreen-Code (Kernel-Power 41, Bugcheck 0) |
| 18.11.2026 12:47 | 0x133 DPC_WATCHDOG_VIOLATION (Argument 1 = 0: einzelner DPC über dem Zeitlimit) |
| 18.11.2026 12:51 | harter Absturz ohne Bluescreen, 15 s nach dem Neustart |

## Erkenntnisse
- Der 0x133-Dump zeigt nur den Bluescreen-Stack. Die Kernel-Symbole passten nicht zum Build, der schuldige Treiber ist damit **nicht bestimmt**.
- Mehrere harte Aussetzer ohne Bluescreen deuten auf Energieverwaltung, Firmware/BIOS, Hardware (Strom, Temperatur, RAM, SSD) oder einen Treiber auf niedriger Ebene hin.
- Auffällige Treiber: `AMDRyzenMasterDriver.sys` (kommt mit AMD Software, RyzenMasterSDK), `inpoutx64.sys` (Port-Zugriffstreiber, seit 28.02.2025 auf dem System, Herkunft unbekannt), `rodeconnectvad.sys`, `ScpVBus.sys`, `VBoxUSBMon.sys` (usbipd-win).
- Der AMD-Chipsatztreiber 8.09.28.1124 wurde am 10. und 11.11. installiert. Dabei scheiterte die Konfiguration des **AMD MicroPEP Driver** mit Fehler 1308 (Quelldatei `amdmicropep.sy_` fehlte). Der erste neue Absturz war am 14.11. Zeitlicher Zusammenhang, kein Beweis.
- Die Abstürze im Mai/Juni lagen ca. drei Wochen nach der Installation von RØDE Connect (05.05.2026).
- Akku unauffällig: volle Ladekapazität = Designkapazität (57,75 Wh).

## Durchgeführte Maßnahmen
1. Vollständigen Speicherabzug aktiviert (CrashDumpEnabled = 1). Auslagerungsdatei 24 GB, nach dem Neustart kein neuer Fehler von volmgr. Bei 32 GB RAM nur knapp ausreichend, falls ein Dump fehlschlägt: Auslagerungsdatei manuell auf mindestens 33 GB setzen.
2. RØDE Connect (virtuelles Audiogerät `ROOT\MEDIA\0000`) deaktiviert. Das USB-Mikrofon bleibt nutzbar.
3. AMD-Chipsatztreiber 8.08.12.551 installiert (AMD-Installer, Signatur gültig). Kein Fehler 1308, "AMD Micro PEP Device" läuft ohne Fehlercode, `AmdMicroPEP.sys` 1.0.47.1.
4. Windows-Speicherdiagnose für den nächsten Start vorgemerkt (`bcdedit /bootsequence {memdiag}`).
5. WinDbg installiert; Dumps wurden zur Auswertung lokal kopiert.

## Offen
- Speicherdiagnose laufen lassen (Neustart nötig, ca. 20–40 Minuten) und das Ergebnis auswerten.
- Beobachten, ob nach dem Chipsatztreiber-Wechsel Abstürze ausbleiben (mehrere Tage, Meet-Calls).
- BIOS: Hersteller nach einer neueren Version fragen. Keine BIOS-Dateien anderer Hersteller aufspielen.
- Energieoptionen testen: PCIe-Link-Energieverwaltung und selektives USB-Energiesparen auf "Aus".
- Optional: Speicherintegrität (VBS) testweise ausschalten, Chrome-Hardwarebeschleunigung ausschalten, älteren Grafiktreiber testen.
- Beim nächsten Bluescreen: vollständigen Dump mit Symbolen auswerten.
- SSD-Detailwerte (Verschleiß, Fehlerzähler) nur mit Adminrechten lesbar, z. B. mit HWiNFO oder CrystalDiskInfo.
- `inpoutx64.sys`: bei weiteren Abstürzen testweise deaktivieren.

## Nachtrag 19.11.2026
- Neuer harter Absturz am 19.11. um 14:04:16 (Kernel-Power 41, Bugcheck 0). **Kein Dump**, weder Minidump noch MEMORY.DMP: Windows kam nicht mehr bis zum Bluescreen-Handler.
- Danach Speicherdiagnose, BitLocker-Wiederherstellung und TPM-Zugriff gestört. Nach kaltem Neustart (15:06) lief alles. TPM 2.0 (AMD fTPM, Firmware 6.29.0.6) meldet sich bereit, LockoutCount 2. Secure Boot ist **ausgeschaltet**, VBS/HVCI sind an.
- Die Speicherdiagnose wurde ausgeführt (Boot-Eintrag verbraucht), ein Ergebnisereignis ist in den Protokollen aber nicht auffindbar. Test wiederholen und Ergebnis über das Windows-Tool "Speicherdiagnose" bzw. Ereignisanzeige prüfen.
- Älteste Hinweise: LiveKernelReports vom 21.12.2025 (ResourceTimeout) und 29.12.2025 (WATCHDOG, Reason 0x80e). Mit den vorhandenen Symbolen nicht auswertbar.
- WHEA: einzelner korrigierter PCIe-Fehler am Root Port 0:2.2 am 10.11.2026.

## Änderung 19.11.2026: Energieoptionen (aktiver Plan 381b4222-f694-41f0-9685-ff5bb260df2e)
- PCI Express → Verbindungszustand-Energieverwaltung: vorher 2 (maximale Einsparung), jetzt 0 (Aus), Netz- und Akkubetrieb.
- USB → Selektives USB-Energiesparen: vorher 1 (aktiviert), jetzt 0 (deaktiviert), Netz- und Akkubetrieb.
- Zurücksetzen: `powercfg /setacvalueindex <Plan> 501a4d13-42af-4429-9fd1-a8218c268e20 ee12f906-d277-404b-b6da-e5fa1a576df5 2` (analog `/setdcvalueindex`), und für USB `2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 1`.

## Änderung 19.11.2026: inpoutx64.sys deaktiviert
- Dienst `inpoutx64`: Starttyp vorher 2 (Automatisch), jetzt 4 (Deaktiviert), Dienst gestoppt. Datei bleibt unverändert in `C:\Windows\System32\drivers`.
- Rückgängig: `sc.exe config inpoutx64 start= auto` (als Administrator), danach Neustart.

## Änderung 19.11.2026: AMD-Auto-Update gestoppt, Chipsatz erneut 8.08.12.551
- Befund: Am 18.11. um 15:51 hat ein AMD-Prozess unter dem Systemkonto wieder 8.09.28.1124 installiert. MicroPEP scheiterte erneut mit Fehler 1308, die Gesamtinstallation wurde als fehlgeschlagen gemeldet.
- Geplante Aufgabe `\AMDInstallLauncher` (`C:\Program Files\AMD\CIM\Bin64\InstallManagerApp.exe /InstallAUEP`) deaktiviert. Rückgängig: `Enable-ScheduledTask -TaskName AMDInstallLauncher` (als Administrator).
- 8.08.12.551 um 16:26 erneut installiert, erfolgreich, ohne Fehler 1308. Alle Chipsatz-Geräte auf OK.
- Grafiktreiber-Updates jetzt manuell über AMD Software prüfen.

## Änderung 19.11.2026: Energieoptionen zurückgesetzt
- Auf Wunsch wieder auf die alten Werte gestellt: PCIe-Verbindungszustand-Energieverwaltung 2 (maximale Einsparung), selektives USB-Energiesparen 1 (aktiviert), Netz- und Akkubetrieb.

## Nachtrag 24.11.2026
- Absturz am 24.11. kurz nach 21:39, etwa eine Minute nach einem normalen Neustart (Start 21:38:57). Kernel-Power 41 mit Bugcheck 0, **kein Speicherabbild** (weder MEMORY.DMP noch Minidump). Bei einem harten Reset ohne Bluescreen schreibt Windows nie ein Abbild.
- Am 23.11. meldete volmgr (Id 49), dass die Auslagerungsdatei für das vollständige Abbild nicht reicht (24 GB Auslagerungsdatei, 23,75 GB sichtbarer RAM).
- Windows-Version: 26H2 Build 26300.9974, also ein Vorabversions-Build. Das erklärt auch, warum die Debug-Symbole nicht passen.
- Muster: Zwei harte Abstürze kurz nach dem Start (18.11. 15 s, 24.11. ca. 1 min).
- Hyper-V-vSwitch meldet seit 12.10.2026 täglich 50–200 Mal zu langsame Vorgänge (Id 285, u. a. OID_GEN_STATISTICS am Host-vNIC), auch direkt vor dem 0x133-Absturz am 18.11. WSL läuft mit `networkingMode=mirrored`. Zusammenhang mit den Abstürzen nicht bewiesen.

## Änderung 24.11.2026: Speicherabbild-Typ
- CrashDumpEnabled von 1 (vollständig) auf 2 (Kernel-Speicherabbild) gesetzt. Ziel: `C:\Windows\MEMORY.DMP`, wirksam nach dem nächsten Neustart. WSL-Netzwerk bleibt auf `mirrored`.

## Nachtrag 24.11.2026, 21:48 – Auslöser LM Studio
- Erneuter harter Absturz (Kernel-Power 41, Bugcheck 0), **kein Speicherabbild**, keine WHEA-Ereignisse.
- LM-Studio-Protokoll (`%APPDATA%\LM Studio\logs\main.log`): Beide Abstürze am 24.11. (ca. 21:41 und 21:48) folgten unmittelbar auf das Laden eines 7,58-GB-Modells mit **20 Schichten auf der GPU** (Vulkan-Backend llama.cpp 2.82.0, Radeon 680M, gemeinsamer Arbeitsspeicher). Danach kein weiterer Logeintrag.
- Ladevorgänge nur auf der CPU (0 GPU-Schichten) liefen am selben Abend ohne Absturz.
- Am 23./24.11. liefen aber auch viele GPU-Ladevorgänge (bis 18,8 GB) ohne Absturz. GPU-Last ist also ein starker Auslöser, aber nicht in jedem Fall.
- Bewertung: Spricht für ein Problem bei hoher GPU- und Speicherlast: Grafiktreiber (amdkmdag 32.0.21045), Arbeitsspeicher oder Stromversorgung/Temperatur. Google Meet nutzt ebenfalls die GPU.

## Änderung 24.11.2026: Grafiktreiber Adrenalin 26.8.1
- AMD Adrenalin 26.8.1 (WHQL, empfohlen) von drivers.amd.com installiert, Signatur gültig. Radeon 680M jetzt mit Treiber **32.0.21045.5002 vom 17.08.2026** (vorher 32.0.21045.16010 vom 16.10.2026), Status OK.
- Die Installation hat die Aufgabe `AMDInstallLauncher` wieder aktiviert. Sie ist erneut deaktiviert.
- Neu angelegt: Aufgabe `AMD Install Manager - Check For Updates` (Ready), nicht geändert.
- Test: In LM Studio dasselbe 7,58-GB-Modell mit 20 GPU-Schichten laden.
- Aufgabe `AMD Install Manager - Check For Updates` (`AMDInstallManager.exe -CheckForUpdates`) deaktiviert. Rückgängig: `Enable-ScheduledTask -TaskName 'AMD Install Manager - Check For Updates'` (als Administrator).

## Nachtrag 25.11.2026 – Absturz trotz Grafiktreiber 26.8.1
- Harter Absturz am 25.11. kurz nach 09:06 (Kernel-Power 41, Bugcheck 0), kein Abbild, keine WHEA-Ereignisse. Aktiver Grafiktreiber: 32.0.21045.5002 (26.8.1).
- Am Vorabend mit 26.8.1 drei Ladevorgänge mit 20 GPU-Schichten (22:03, 22:07, 22:16) ohne Absturz.
- Heute: Modell um 09:00 mit 25 GPU-Schichten und 65.536 Kontext geladen, danach Nutzung über opencode. Absturz einige Minuten später während der Rechenlast, nicht beim Laden.
- Bewertung: Der ältere Grafiktreiber beseitigt das Problem nicht. Dauerlast auf GPU und gemeinsamen Arbeitsspeicher bleibt der Auslöser. Spricht eher für Hardware (Arbeitsspeicher, Stromversorgung, Temperatur) oder Firmware als für den Treiber.

## Korrektur 25.11.2026: Windows-Version
- Die frühere Einordnung als "Vorabversion" war **falsch**. Das Gerät ist in keinem Insider-Kanal angemeldet (keine WindowsSelfHost-Einträge). 26H2 Build 26300.9974 ist ein reguläres Funktionsupdate auf demselben Kern wie 24H2/25H2 (BuildLabEx 26100.1 ge_release), freigeschaltet per Aktivierungspaket.
- Ein Wechsel auf eine "stabile" Windows-Version ist damit kein sinnvoller Lösungsweg.
- Dass die Debug-Symbole nicht passten, hat also eine andere Ursache (z. B. noch nicht veröffentlichte Symbole für diesen Patchstand).

## Änderung 25.11.2026: Grafiktreiber 26.10.1 WHQL
- Adrenalin 26.10.1 WHQL (empfohlen) installiert, Signatur gültig. Aktiver Treiber wieder **32.0.21045.16010 vom 16.10.2026**.
- Die Installation hatte beide AMD-Update-Aufgaben wieder aktiviert. `AMDInstallLauncher` und `AMD Install Manager - Check For Updates` sind erneut deaktiviert. `AMDRyzenMasterSDKTask` (Leistungsmesswerte) bleibt aktiv.

## HWiNFO-Auswertung 25.11.2026, 09:13–10:37 (kein Absturz)
- CPU max. 84,5 °C, GPU max. 84,4 °C (09:20), keine thermische Drosselung (HTC/PROCHOT nie aktiv). Thermal Limit max. 75 %.
- CPU-Leistung max. 53 W, GPU-ASIC max. 53 W. Leistungsbedingte Drosselung 229 Mal, strombedingte 19 Mal (normales Verhalten bei Volllast).
- Arbeitsspeicher zeitweise **95–99 % ausgelastet** (09:18–09:21, 09:25–09:30, 10:10–10:17), Auslagerungsdatei bis 31,5 %.
- Akku zwischen 60 und 99 %, Ladeleistung bis 33 W.
- Bewertung: Temperatur und Leistung unauffällig für dieses Gerät. Auffällig ist der volle Arbeitsspeicher bei LM-Studio-Last.
- Die Aufzeichnung endet um 10:37 (Treiberinstallation), danach lief kein Logging mehr.

## HWiNFO-Auswertung Absturz 25.11.2026, ca. 11:02:55 (Treiber 26.10.1)
- Log `Downloads\261125_10_hwinfo_log.CSV`, letzter Messpunkt 11:02:54, Neustart 11:03:04. Wieder harter Reset ohne Abbild.
- Ab 11:02:24 plötzliche Volllast, GPU-Auslastung 100 %. Etwa 30 s später Absturz.
- Letzte Werte: CPU 67 °C, GPU 66 °C, CPU-Leistung ca. 36 W, GPU-ASIC ca. 35 W (Spitze 43 W um 11:02:44), Arbeitsspeicher 51 %, Auslagerungsdatei 0,1 %, Akku 100 % am Netz.
- Im letzten Messpunkt erstmals gleichzeitig **Drosselung wegen Leistung und wegen Strom** (EDC-Stromgrenze).
- Bewertung: Weder Überhitzung noch voller Arbeitsspeicher. Absturz bei schnellem Lastanstieg auf GPU/SoC mit Erreichen der Stromgrenze. Spricht für Stromversorgung (Spannungswandler, Lastspitzen) oder Instabilität von SoC/GPU/Speichercontroller unter Last, weniger für Treiber oder Software.

## Änderung 25.11.2026: CPU-Boost abgeschaltet (Test)
- Energieplan 381b4222-f694-41f0-9685-ff5bb260df2e, "Maximaler Leistungszustand des Prozessors": vorher 100 %, jetzt **99 %** (Netz und Akku). Damit läuft die CPU ohne Boost.
- Zweck: Lastspitzen und Stromgrenze vermeiden. Bleiben die Abstürze bei GPU-Last aus, stützt das die Spur Stromversorgung.
- Rückgängig: `powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 100`, ebenso `/setdcvalueindex`, danach `powercfg /setactive SCHEME_CURRENT`.

## Nachtrag 25.11.2026, ca. 11:15 – Absturz trotz abgeschaltetem Boost
- Harter Absturz zwischen 11:03 und 11:16 (Neustart 11:16:35), kein Abbild, kein HWiNFO-Log (Logging lief nicht).
- Der maximale Prozessorzustand stand nachweislich auf 99 % (Boost aus). Der Test spricht damit gegen CPU-Lastspitzen als alleinige Ursache.
- Auf Wunsch wieder auf **100 %** zurückgesetzt (Netz und Akku).

## Nachtrag 25.11.2026, ca. 19:06–19:08
- 19:03:33 normaler Neustart durch dich, Start 19:05:15. LM Studio lud um 19:06:00 ein Modell mit **25 GPU-Schichten** (Kontext 32.768). Harter Absturz vor 19:08:56, kein Abbild.
- In dieser Sitzung lief **kein HWiNFO-Logging**. Das Log `261125_18` endet beim Neustart um 19:03.
- Im Log `261125_18` (18:24–19:03): CPU max. **100,9 °C**, GPU max. **100,1 °C**, Thermal Limit max. **99,9 %**, Arbeitsspeicher max. 96,9 %. Die Kühlung reicht bei Last nicht aus.
- Bilanz: Jeder dokumentierte Absturz seit 24.11. folgte auf LM Studio mit GPU-Schichten. Ladevorgänge nur auf der CPU blieben stabil.

## HWiNFO-Auswertung Absturz 25.11.2026, ca. 19:12 (Log `261125_19`)
- LM Studio lud 19:09:40 ein Modell mit 25 GPU-Schichten. Volllast ab 19:11:19, letzter Messpunkt 19:11:59, Neustart 19:12:08. Kein Abbild.
- Unter Last: CPU-Paket konstant ca. **52 W** (Leistungsgrenze, Drosselung "Leistung" durchgehend aktiv, "Strom" mehrfach), GPU 100 %, GPU-Takt ca. 2,2 GHz, Speichertakt am Maximum (2.396 MHz), Arbeitsspeicher 85 %.
- Temperaturen beim Absturz CPU **79,8 °C**, GPU 79 °C, Thermal Limit 71 %. Keine Überhitzung.
- Auffällig: Beim Lastbeginn fiel die **Akku-Ladeleistung von 32,8 W auf 8 bis 12 W** (Akku 66 %). Das 100-W-Netzteil ist damit am Limit: Das System zieht unter Last fast die gesamte Netzteilleistung.
- Bewertung: Überhitzung scheidet für diesen Absturz aus. Das Netzteil läuft an seiner Grenze, ist aber nicht sicher die Ursache, denn am 25.11. um 11:02 stürzte der Rechner auch mit vollem Akku (ohne Laden) ab. Nächster aussagekräftiger Test: dieselbe Last **nur im Akkubetrieb**.

## HWiNFO-Auswertung Absturz 25.11.2026, ca. 19:16:45 – Akkubetrieb (Log `261125_19_2`)
- Netzteil um ca. 19:16:39 abgezogen (Laderate wechselt von +33 W auf −33 W). Akku 70 %.
- 19:16:43 Volllast (GPU 100 %, Leistungsgrenze aktiv). Letzter Messpunkt 19:16:45, also **ca. 2–6 s nach Lastbeginn** Absturz.
- Akkuspannung fiel dabei von 17,29 V (am Netz) auf 16,23 V, 16,13 V und zuletzt **15,45 V** bei −42,7 W Entladung.
- CPU nur 48 °C, Arbeitsspeicher 94 %.
- Bewertung: **Das Netzteil scheidet als Ursache aus**, der Absturz passiert auch im Akkubetrieb, sogar schneller. Gemeinsamer Nenner aller Abstürze: plötzliche hohe GPU-/SoC-Last. Verdächtig bleiben die Stromversorgung auf der Hauptplatine (Spannungswandler), der Akku (starker Spannungseinbruch, nur auf Akku relevant) oder die Stabilität von GPU/Speichercontroller/Arbeitsspeicher. Ein Software- oder Treiberfehler ist sehr unwahrscheinlich (drei Grafiktreiber, gleiches Bild).

## 25.11.2026: Windows-Speicherdiagnose erneut vorgemerkt
- `bcdedit /bootsequence {memdiag}` gesetzt, Test startet beim nächsten Neustart. Empfehlung: F1 → Testmix "Erweitert", Durchläufe mindestens 2. Ergebnis danach in der Ereignisanzeige (Quelle MemoryDiagnostics-Results) prüfen.

## Speicherdiagnose 25./26.11.2026 (Zwischenstand)
- Windows-Speicherdiagnose über Nacht, Stand am Morgen: Durchlauf 2 von 2 zu 21 %, gesamt 60 %. Status: **"Bisher wurden keine Probleme gefunden."**
- Bewertung: Ein defekter Riegel wird dadurch unwahrscheinlicher, ist aber nicht ausgeschlossen. Der Windows-Test belastet nur den Speicher allein, nicht gleichzeitig GPU und Speichercontroller.

## Absturz 26.11.2026 14:27 – Bluescreen beim Aufwachen, Kernel-Abbild ausgewertet
- Kernel-Power 41: Bugcheck **0x133** (DPC_WATCHDOG_VIOLATION), ConnectedStandby = true, also beim Aufwachen aus dem Modern Standby. Kernel-Abbild `C:\Windows\MEMORY.DMP` (1,87 GB) geschrieben.
- Parameter: Arg1 = 1 (**kumulative** Zeit auf DISPATCH_LEVEL zu lang, 0x1E00 Ticks), DPC_QUEUE_EXECUTION_TIMEOUT_EXCEEDED.
- Stack (Modulnamen verlässlich, nt-Funktionsnamen wegen falscher Symbole nicht): ACPI-Auswertung (ACPI.sys) wird ständig von GPIO-Interrupts unterbrochen: **amdgpio2.sys** → msgpioclx.sys → Wdf01000. Der Watchdog schlägt im GPIO-Pfad zu.
- Treiber: AMD GPIO Controller `amdgpio2.sys` **2.2.0.137 (22.03.2026)**, im DriverStore zusätzlich 2.2.0.136 (10.11.2025).
- Am GPIO hängen u. a. Touchpad (I2C-HID, PNP0C50) und "GPIO-Laptop/Slate-Indikatortreiber" (ACPI\INT33D3, Tablet-/Deckelmodus).
- Bewertung: Erstmals ein konkreter Verursacher im Abbild: ein **GPIO-Interrupt-Sturm** über den AMD-GPIO-Treiber während ACPI-Vorgängen. Der frühere 0x133 vom 18.11. passt dazu. Ob die harten Resets unter GPU-Last dieselbe Ursache haben, ist nicht belegt.
- Speicherdiagnose: kein Ergebnisereignis in der Ereignisanzeige gefunden.

## Änderung 26.11.2026: AMD-GPIO-Treiber auf 2.2.0.136
- Treiberpaket 2.2.0.137 (oem16.inf) lokal gesichert und aus dem Treiberspeicher entfernt. AMD GPIO Controller nutzt jetzt **2.2.0.136 (oem13.inf)**, Status OK. Neustart nötig, damit der alte Treiber entladen wird.
- Rückgängig: `pnputil /add-driver "<Sicherungsordner>\amdgpio2-2.2.0.137\amdgpio2.inf" /install` (als Administrator), danach Neustart.
- Hinweis: Eine erneute Installation des Chipsatzpakets 8.09.28.1124 oder Windows Update kann 2.2.0.137 zurückbringen.

## Änderung 26.11.2026: Slate-Indikator erzwungen deaktiviert
- Gerät `ACPI\INT33D3\5&15D725F4&0` ("GPIO-Laptop/Slate-Indikatortreiber"). Normales Deaktivieren lehnte Windows ab ("erforderliches Systemgerät"). Auf Wunsch mit `pnputil /disable-device ... /force` deaktiviert, wirksam nach Neustart.
- Folge: Keine automatische Umschaltung Laptop/Tablet-Modus mehr.
- Rückgängig (Administrator): `pnputil /enable-device "ACPI\INT33D3\5&15D725F4&0"`, danach Neustart. Falls Windows nicht startet: abgesicherter Modus über Windows-Wiederherstellung, dort im Geräte-Manager unter "Eingabegeräte (Human Interface Devices)" wieder aktivieren.

## Absturz 26.11.2026 ca. 17:00 und GPU-Watchdog-Berichte
- Harter Reset kurz nach 16:59:50 (LM Studio lädt Modell mit 25 GPU-Schichten), Kernel-Power 41 mit Bugcheck 0, kein neues Abbild.
- In `C:\Windows\LiveKernelReports\WATCHDOG` liegen seit 24.11. acht neue Berichte (24.11. 22:04; 25.11. 09:20, 09:21, 11:23, 11:27, 12:29, 12:33; 26.11. 16:52).
- Ausgewertet (26.11. 16:52 und 25.11. 09:20): **LiveKernelEvent 0x141 VIDEO_ENGINE_TIMEOUT_DETECTED**, verantwortliches Modul jeweils **amdkmdag.sys** (AMD-Grafiktreiber, einmal Version vom 10.10.2026, einmal vom 08.08.2026).
- Bedeutung: Die Radeon-680M-GPU reagiert unter LM-Studio-Last nicht mehr rechtzeitig. Windows erkennt das nach der Standard-Frist von 2 Sekunden (TDR) und setzt die GPU zurück. Manchmal gelingt das, manchmal endet es im harten Reset des ganzen Systems.
- Bewertung: Wahrscheinlichste Ursache der Abstürze unter Last: **GPU-Hänger bei langen Vulkan-Rechenaufträgen** (llama.cpp) mit fehlschlagender GPU-Wiederherstellung. Tritt mit zwei Treiberversionen auf. Möglich sind zu lange Rechenaufträge für die 2-s-Frist oder eine echte GPU-Instabilität.

## Änderung 26.11.2026: GPU-Zeitüberschreitung (TDR) auf 60 s
- `HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers`: **TdrDelay = 60**, **TdrDdiDelay = 60** (DWORD). Vorher nicht gesetzt (Windows-Standard 2 s bzw. 5 s). Wirksam nach Neustart.
- Test: LM Studio mit GPU-Schichten. Stabil → zu lange Rechenaufträge waren die Ursache. Weiter Hänger/Resets → GPU-Instabilität wahrscheinlicher.
- Rückgängig (Administrator): `Remove-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -Name TdrDelay,TdrDdiDelay`, danach Neustart.

## Beobachtung 26.11.2026 ca. 18:10: Lüfter laufen nach Aufwachen nicht
- Nach dem Aufwachen aus dem Modern Standby (18:10:02, per Einschaltknopf) drehten die Lüfter unter LM-Studio-Last nicht hoch, CPU ca. 91 °C. Am 25.11. gleiche Beobachtung (bis 100 °C).
- Die ACPI-Thermozone \_TZ.TZ01 meldet keine aktiven Kühlstufen (_AC0–_AC4 = 0 K). Windows steuert die Lüfter also nicht, das macht der Embedded Controller (EC) der Firmware selbst.
- Das Gerät kennt nur Modern Standby (S0) und Ruhezustand, kein S3.
- Bewertung: Verdacht auf einen Firmware-Fehler: Die Lüftersteuerung des EC kommt nach Modern Standby nicht richtig zurück. Abhilfe ohne BIOS-Update: Modern Standby meiden und stattdessen Ruhezustand oder Herunterfahren nutzen. Zu prüfen ist noch, ob die Lüfter nach einem Kaltstart unter Last normal hochdrehen.

## Änderung 26.11.2026 (durch dich): Energie sparen nach Leerlauf = Nie
- Automatischer Modern Standby nach 3 Minuten Leerlauf abgeschaltet. Danach ohne Neustart LM Studio gestartet: **Lüfter drehen unter Last hoch**.
- Bewertung: Die Lüftersteuerung war nicht dauerhaft gestört. Ob die Änderung selbst sie wieder in Gang gebracht hat oder ob sie nur zeitweise ausfällt (z. B. kurz nach dem Aufwachen), ist offen. Weiter beobachten, vor allem nach dem Aufwachen aus dem Standby bzw. Ruhezustand.

## Absturz 26.11.2026 ca. 19:56 – TDR-Einstellung noch nicht aktiv
- Harter Reset nach LM-Studio-Ladevorgängen mit GPU-Schichten (19:52:50, 19:55:05 max, 19:55:48 mit 25 Schichten). Neustart 19:56:45, kein Abbild, kein HWiNFO-Log.
- **Der Test war noch nicht aussagekräftig:** TdrDelay/TdrDdiDelay wurden um 17:05 gesetzt, der Rechner lief aber seit 17:00 ohne Neustart. Die neuen Werte waren deshalb noch nicht aktiv. Erst seit dem Start um 19:56:45 gelten 60 s.
- Weiterer GPU-Watchdog-Bericht: WATCHDOG-20261126-1710.dmp (17:10, nicht ausgewertet).

## 27.11.2026: Aufgabe AMDInstallLauncher – Herkunft der Reaktivierung
- Erneut deaktiviert. Die Aufgabe hat **keinen Zeitauslöser**. Sie startet `InstallManagerApp.exe /InstallAUEP` nur, wenn AMD Software sie aufruft. Sie läuft im Benutzerkontext (angemeldeter Benutzer, höchste Rechte). Noch nie ausgeführt (LastRunTime 1999).
- Die Aufgabendatei wurde am 26.11. um **18:10:07** neu angelegt und am 27.11. um **09:19:09** geändert. Beides jeweils **3–5 s nach dem Aufwachen bzw. Entsperren** (18:10:02, 09:19:06). Keine Installationen zu diesen Zeiten.
- Schluss: Sehr wahrscheinlich legt **AMD Software (Radeonsoftware.exe)** die Aufgabe bei jedem Sitzungsstart wieder an bzw. schaltet sie ein. Das Aufgabenplanungs-Protokoll ist nicht aktiviert, ein direkter Beleg fehlt.
- "AUEP" steht vermutlich für das **AMD User Experience Program** (Nutzungsdaten), nicht für Treiber-Updates. Die frühere Annahme, diese Aufgabe habe am 18.11. den Chipsatztreiber nachinstalliert, war damit wahrscheinlich falsch. Jene Installation lief unter dem Systemkonto, vermutlich über die inzwischen verschwundene Aufgabe "AMD Install Manager - Check For Updates".

## Absturz 28.11.2026 ca. 19:30 – trotz TdrDelay 60 s
- TdrDelay/TdrDdiDelay = 60 s seit Start am 26.11. 19:56:45 aktiv.
- Am 26.11. um **20:01** trotzdem GPU-Watchdog **0x141 VIDEO_ENGINE_TIMEOUT_DETECTED**, Modul **amdkmdag.sys** (Treiber vom 10.10.2026). Die GPU hat also **länger als 60 Sekunden** nicht reagiert. Das ist ein echter GPU-Hänger, kein zu langer Rechenauftrag.
- Am 26.11. 20:04–20:31 mehrere GPU-Ladevorgänge (25 Schichten) ohne Absturz.
- Am 28.11. harter Reset nach LM-Studio-Ladevorgang um 19:29:14 (alle Schichten auf der GPU, Kontext 65.536), Neustart 19:31:09. Kein Abbild, kein HWiNFO-Log.
- Bewertung: Die 60-s-Frist behebt das Problem **nicht**. Die Radeon 680M hängt unter Vulkan-Rechenlast wirklich fest, mit verschiedenen Treiberversionen, am Netz und auf Akku. Damit spricht alles für eine **Instabilität der GPU bzw. des SoC unter Rechenlast** (Hardware oder Firmware). Abhilfe ohne Reparatur: LM Studio ohne GPU-Schichten nutzen.

## 28.11.2026 19:31–19:38: Einfrieren ohne LM Studio – SSD-Hänger entdeckt
- Nach dem Absturz um 19:31 wurde das System ohne GPU-Last extrem langsam, Mauszeiger fror ein, Neustart um 19:38:51 über das Startmenü.
- Systemprotokoll 19:35–19:38: Dienste brechen ab bzw. reagieren nicht (WerSvc, SysMain, Schedule, TextInputManagementService), mehrfach **"Registrierung konnte die Struktur nicht entleeren"** (Kernel-General 6, Schreibfehler), **NTFS 55: Beschädigung im Dateisystem auf C: erkannt**.
- Storport-Protokoll (NVMe-SSD, Port 0/Target 0): **Id 557 "An IO took more than 30000 ms to complete"** (14×) und **Id 554 "Queued IO exceeded threshold"** (10×) am 26.11. 14:51 und 18:10, 27.11. 15:48 und 16:27, 28.11. 13:06 und 18:04.
- SSD "1TB SSD", Firmware SN13126: Windows meldet "Healthy", Verschleiß 0 %, aber **Höchsttemperatur 90 °C**. Fehlerzähler liefert der Treiber nicht.
- Bewertung: Die **Systemplatte hängt zeitweise über 30 Sekunden**. Das erklärt Einfrieren, Dienstabbrüche und Dateisystemfehler. Mögliche Ursachen: SSD-Firmware oder Energiesparzustände der SSD (vor allem nach dem Aufwachen, z. B. 26.11. 18:10), Überhitzung der SSD oder ein beginnender SSD-Defekt. Ein Zusammenhang mit den harten Resets ist möglich, aber nicht belegt.
- Dringend: Datensicherung, dann Dateisystemprüfung und SSD-Zustand mit Herstellerdaten prüfen.

## SSD-Daten (smartctl 7.5, 28.11.2026)
- Modell "1TB SSD", Controller-Hersteller-ID **0x1e4b (MAXIO)**, Firmware SN13126, NVMe 1.4.
- SMART: **PASSED**, Critical Warning 0x00, Reserve 100 %, **Verbrauch 1 %**, **Media and Data Integrity Errors 0**, Fehlerlog-Einträge 1.050 (in den letzten 16 Einträgen keine Fehler, typisch für abgelehnte Befehle, nicht für Datenfehler).
- Temperatur 44 °C. **Zeit über Warn- (90 °C) und kritischer Schwelle (95 °C): 0 Minuten.** Korrektur: Der Wert "TemperatureMax 90" aus Windows war die Warnschwelle, keine gemessene Temperatur. Überhitzung der SSD ist damit unwahrscheinlich.
- Unsichere Abschaltungen: 113. Stromzyklen: 17.344 bei angeblich 279 Betriebsstunden. Das passt nicht zusammen und spricht dafür, dass der Controller Energiesparzustände mitzählt bzw. die Stunden falsch zählt.
- Tiefe Energiesparzustände PS3/PS4 mit 10 ms bzw. **45 ms** Aufwachzeit.
- Bewertung: Die SSD ist **nicht verschlissen** und meldet **keine Datenfehler**. Die IO-Hänger >30 s passen eher zu **Firmware- oder Energiespar-Problemen** des günstigen MAXIO-Controllers als zu einem Defekt. Prüfbar mit einem SSD-Selbsttest und testweisem Abschalten der tiefen Energiesparzustände.
- SSD-Kurztest (smartctl -t short) am 28.11.2026: **"Completed without error"**.

## Änderung 28.11.2026: Energiesparzustände der SSD (APST) abgeschaltet
- Versteckte Energieoptionen im aktiven Plan (Untergruppe Festplatte 0012ee47-…): Primary/Secondary NVMe Idle Timeout und Primary/Secondary NVMe Power State Transition Latency Tolerance jeweils **0** (Netz und Akku). Damit wechselt die SSD im Betrieb nicht mehr selbst in die tiefen Zustände PS3/PS4. Sofort wirksam.
- Die Werte vorher ließen sich nicht auslesen (Abfrage ohne /qh), vermutlich Windows-Standard.
- Rückgängig: in `powercfg.cpl` beim aktiven Plan "Standardeinstellungen für diesen Energiesparplan wiederherstellen" (setzt auch andere Plan-Einstellungen zurück, z. B. "Energie sparen nach").
- Test: Beobachten, ob im Storport-Protokoll weiter Id 557 ("IO took more than 30000 ms") auftaucht.

## 28.11.2026 22:36: Lüfter regeln nach Aufwachen aus dem **Ruhezustand** nicht
- 20:37:27 Ruhezustand über Deckel/Taste (Kernel-Power 42), 22:36:15 Aufwachen mit Starttyp 0x2 (Fortsetzen aus dem Ruhezustand). Danach Lüfterregelung erneut ausgefallen.
- Damit betrifft das Problem **nicht nur den Modern Standby**, sondern auch den Ruhezustand.
- Hinweis: Auf diesem Gerät führt auch das Ausschalten des Bildschirms in den Modern Standby ("Idle Timeout", z. B. 20:13), unabhängig von "Energie sparen nach: Nie".
- Hypothese (nicht belegt): Lüftersteuerung des Embedded Controllers bzw. AMD-Plattformsteuerung bekommt nach dem Aufwachen ihre Kühlvorgaben nicht zurück. Am 26.11. liefen die Lüfter nach einer Änderung der Energieeinstellungen ohne Neustart wieder an. Test: nach dem Aufwachen den Windows-Energiemodus einmal umschalten.
- Energiemodus umschalten brachte die Lüfter **nicht** zurück.
- Kein Hersteller-Lüftertool gefunden (Autostart, Aufgaben, Dienste). Die Lüfter regelt allein die Firmware bzw. der Embedded Controller. Ausfall nach Ruhezustand **und** Modern Standby spricht für einen **Firmware-Fehler**, den nur ein BIOS-/EC-Update beheben kann.

## Nachtrag 29.11.2026: SSD-Energiesparzustände ohne Wirkung
- Nach dem Abschalten von APST (28.11. 20:08) weiter Storport 557 "IO took more than 30000 ms": 28.11. 22:36 (Aufwachen aus dem Ruhezustand), 29.11. 12:21, 12:36, 14:04, 14:38, 15:07. In 7 Tagen insgesamt 78 Ereignisse.
- Bewertung: APST ist nicht die Ursache der SSD-Hänger. Ursache offen (SSD-Firmware, Controller oder Plattform).

## Korrektur 29.11.2026: Storport 557 ist ein Messartefakt
- `RequestDuration_ms = 0`, die angebliche Wartezeit entspricht in 25 von 34 Fällen der Zeit seit dem letzten Aufwachen (bis 20,6 h). Die übrigen haben unplausible Bearbeitungszeiten (bis 19,8 h). Keine echten SSD-Hänger.
- APST ist laut NVMe Get Features 0x0C wirklich aus. WHEA-PCIe-Fehler betreffen den WLAN-Port 0:2.2, nicht die SSD (0:2.4).
- Details: [SSD-Haenger.md](SSD-Haenger.md).

## 10.12.2026: Audio-Abstürze und Bluescreen 0x7E beim Herunterfahren
- Ausgangslage: seit 10 Tagen ohne echten Neustart, **KB5135566** wartete seit 09.12. 15:55 auf den Neustart.
- 09:48–09:51 zweimal kurz nacheinander Standby und Aufwachen (Taste/Deckel).
- 09:51–09:57: 15 Programmabstürze (13× `msrdc.exe`, 1× Explorer, 1× Windows Terminal), alle in **`wdmaud.drv`** 10.0.26100.9818, Ausnahme 0x80000004, Offset 0x7001. Nach dem Update ist Version .9949 installiert.
- 10:02 Neustart durch den Benutzer, 10:04:44 beim Herunterfahren **Bluescreen 0x7E** (0xC0000005).
- Minidump ausgewertet, Kernel-Symbole passten (10.0.26100.9974): `Ntfs!NtfsFlushVolumeMultiThreadFcbWalkerWorker` → `NtfsFlushVolumeFlushSingleFcb` → `NtfsTeardownStructures` → `nt!ObfDereferenceObject`. Dort Lesezugriff über einen ungültigen Zeiger (`rcx = 0440000685da04f1`). Kein Fremdtreiber im Stack, der Verursacher ist **nicht bestimmbar**.
- 11.12.: `chkdsk C: /scan` ohne Probleme, 0 KB in fehlerhaften Sektoren.
- Bewertung (nicht belegt): einmaliger Fehler durch Windows oder einen Treiber im Zusammenhang mit dem halb eingespielten Update. Bis zur Prüfung am 11.12. keine weiteren Abstürze oder Bluescreens seit 10.12. 10:20.
- Bei Wiederholung: `C:\Windows\MEMORY.DMP` sichern und auswerten.
