# Nbook HX: Lüfter hängen nach dem Aufwachen (EC Wake Fix)

## Gerät
- Notebook „Nbook HX“, Platine **EM_APX938_V2.0**, BIOS **AMI ARB938_V00.26NE2** (18.12.2024)
- AMD Ryzen 9 6900HX / Radeon 680M, Windows 11 (VBS/HVCI aktiv)

## Problem
Nach dem Aufwachen aus **Modern Standby** und aus dem **Ruhezustand** (am 2026-11-30 bestätigt) regeln die Lüfter nicht
mehr hoch. Die CPU erreicht unter Last bis ~100 °C. Nur ein Kaltstart behebt das. Windows steuert die Lüfter nicht
(Thermozone ohne `_ACx`/`_PSV`), die Regelung liegt allein im Embedded Controller (EC).

## Ursache
Die ACPI-Methode `\_SB.PCI0.SBRG.H_EC._REG` initialisiert den EC beim Systemstart:

```
SSD1 = One; SSD2 = One      // EC-RAM 0x40 = 0x11
...
ECCP = 0x86                 // EC-Befehl 0x86 an Port 0x66
```

`_REG` läuft nur, wenn Windows beim Start den EC-Treiber verbindet, **nicht nach dem Aufwachen**. Während des Standbys
setzt der EC 0x40 auf 0 zurück. Ohne den Befehl 0x86 friert er seine Lüfterkurve auf der untersten aktiven Stufe ein
(≈ 2000/2200 U/min, egal wie heiß die CPU wird).

Gemessen bei gleicher CPU-Leistung (~35 W):

| Zustand | Lüfter 1 / 2 | CPU |
|---|---|---|
| nach Kaltstart | ≈ 3590 / 3530 U/min (Stufen bis 117/135) | 70 °C |
| nach Standby (Hänger) | ≈ 2000 / 2200 U/min (fest 56/73) | 83 °C (bei 49 W: 96 °C) |
| Hänger + `0x40 = 0x11` allein | unverändert | 79 °C |
| Hänger + Befehl `0x86` | ≈ 3580 / 3550 U/min, volle Stufenkurve | 68 °C |

Details, Registerkarte und alle Messreihen: [analysis/EC-Registerkarte.md](analysis/EC-Registerkarte.md).

## Der Fix
Eine geplante Aufgabe **„EC Wake Fix“** (läuft als SYSTEM) reagiert auf die Aufwach-Ereignisse
*Kernel-Power 507* (Modern Standby) und *Power-Troubleshooter 1* (Standby/Ruhezustand) und startet
[`ec-wake-fix.ps1`](ec-wake-fix.ps1):

1. 5 s und 45 s nach dem Aufwachen holt es jeweils `_REG` nach: EC-RAM `0x40` lesen (Befehl 0x80), **nur wenn `0x40 = 0x00`**
   `0x11 → 0x40` schreiben (Befehl 0x81), danach **immer** den Befehl `0x86` senden.
2. Antwortet der EC beim Lesen nicht, wird nichts geschrieben. Jede Prüfung wird protokolliert in
   `C:\ProgramData\EcWakeFix\ec-wake-fix.log` (0x40 und Lüfterstufen vorher, Ergebnis, Werte danach).

Warum 0x86 immer: Ein lesbares Merkmal für den Hänger gibt es nicht. Nach dem **Ruhezustand** bleibt 0x40 auf 0x11,
der EC hängt aber trotzdem (Test 2026-11-30: Stufen fest 58/76, der Fix mit der alten Bedingung tat nichts). Die Firmware
selbst sendet 0x86 bei jedem Start; an einem hängenden EC stellt er sofort die volle Lüfterkurve wieder her.

Andere Schreibzugriffe als diese beiden sind im Code gesperrt (zusätzlich zur Port-Sperre im PawnIO-Modul).

### Live-Anzeige der Lüfter (`fan-monitor.ps1`)
[`fan-monitor.ps1`](fan-monitor.ps1) liest alle 2 s Drehzahl von Lüfter 1 (`0x76/0x77`) und Lüfter 2 (`0x79/0x7A`),
die EC-Temperatur (`0x70`) und `0x40` und gibt je Messung eine JSON-Zeile aus. Es ist **nur lesend** (Befehl 0x80).
Die Oberfläche [../nbook-hx-control](../nbook-hx-control/) startet es für ihre Live-Anzeige. Einzeltest als Administrator:
`powershell -ExecutionPolicy Bypass -File .\fan-monitor.ps1 -Once`.
- Das PawnIO-Handle ist nur während einer Messung offen. Alle EC-Zugriffe (Monitor und Fix) halten die Mutexe
  `Global\NbookHxEcAccess` (eigener) und `Global\Access_EC` (gemeinsame Konvention der PawnIO-Programme, z. B.
  LibreHardwareMonitor). Der Fix hält sie für seine ganze Prüfung und hat Vorrang; der Monitor wartet höchstens 100 ms
  und lässt die Messung sonst aus.
- **Nach einem Update** dieses Ordners einmal `install.ps1` ausführen (in der App: EC Wake Fix aus- und wieder einschalten),
  damit die Kopie in `C:\ProgramData\EcWakeFix\` auf demselben Stand ist.

### Voraussetzung
- **PawnIO** muss installiert sein (Installer von [pawnio.eu](https://pawnio.eu) bzw.
  [PawnIO.Setup](https://github.com/namazso/PawnIO.Setup/releases); LibreHardwareMonitor bringt ihn ebenfalls mit).
  Der Treiber ist von Microsoft signiert. Getestet mit PawnIO 2.1.0.
- Das signierte Modul **`LpcACPIEC.bin`** aus [PawnIO.Modules](https://github.com/namazso/PawnIO.Modules/releases)
  (LGPL-2.1, Lizenztext in `LpcACPIEC-COPYING.txt`) liegt in diesem Ordner (Release 0.2.12); `install.ps1` kopiert es mit. Es erlaubt nur Byte-Zugriffe auf die EC-Ports
  0x62/0x66, keinen Speicherzugriff und keine anderen Ports.
- Der gemeinsame Zugriffscode liegt in [`ec-pawnio.ps1`](ec-pawnio.ps1).
- Früher lief der Zugriff über `inpoutx64.sys`. Der Treiber wird nicht mehr gebraucht und kann deinstalliert werden.

### Installation (als Administrator)
```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```
Legt `C:\ProgramData\EcWakeFix` an (nur SYSTEM/Administratoren dürfen schreiben, weil das Skript als SYSTEM läuft)
und registriert die Aufgabe. Probelauf: `Start-ScheduledTask -TaskName 'EC Wake Fix'`, dann das Protokoll ansehen.
Dort steht je Prüfung z. B. „0x40=0x11 0x11 0x11, Luefter 0/0; 0x11->0x40: nicht noetig; 0x86: ok ; danach …“.
Prüfen (nur lesend, als Administrator): `status.ps1` zeigt Aufgabe, Skript und Modul, PawnIO und die letzten Protokollzeilen;
`status.ps1 -AsJson` liefert das maschinenlesbar für die Oberfläche [../nbook-hx-control](../nbook-hx-control/).

### Entfernen (als Administrator)
```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1
```

## Risiken
- Über PawnIO mit `LpcACPIEC` kann jeder Prozess mit Adminrechten die EC-Ports 0x62/0x66 ansprechen, aber keine
  anderen Ports und keinen physischen Speicher. Das ist deutlich enger als das frühere `inpoutx64.sys`.
- Der Fix schreibt in den EC: nur dieselben Werte, die die Firmware beim Start selbst setzt. Den Befehl 0x86 sendet er nach
  jedem Aufwachen zweimal, auch wenn der EC nicht hängt. Direkt danach kann die Lüfterstufe kurz auf 0 fallen und regelt dann neu.
  Falls der EC sich trotzdem merkwürdig verhält: herunterfahren, Netzteil kurz trennen, neu starten.
- Der Fix nutzt die Ports 0x62/0x66 (der MMIO-Weg zum EC-RAM bei `0xFEFF0400` lieferte unter HVCI nur Nullen).
  Der ACPI-EC-Treiber von Windows kennt die Mutexe nicht; gleichzeitige Zugriffe von Windows können einzelne Lesungen stören. Das Skript wiederholt sie und bricht im Zweifel ohne Schreiben ab.
- Nur für dieses Gerät mit diesem BIOS getestet. Nach einem BIOS-Update den Fix entfernen und neu prüfen.

## Analysewerkzeuge (`analysis/tools`)
| Skript | Zweck |
|---|---|
| `ec-port-read.ps1` | EC-RAM über Ports 0x62/0x66 auslesen (nur Lesen) |
| `ec-monitor.ps1` | Messreihe: Tctl, EC-Temperaturen, Lüfterstufen, Drehzahlen; optional Lastphase nach dem Aufwachen und Moduswechsel über `SetOemPowerSwitch` |
| `ec-snapshots.ps1` | vollständige Dumps 0x00–0xBF in Leerlauf, Last und Abkühlphase (für Vergleiche) |
| `ec-set-osready.ps1` | Einzeltest: `0x11 → 0x40`, nur wenn 0x40 = 0x00 |
| `ec-send-0x86.ps1` | Einzeltest: EC-Befehl 0x86 |
| `aml-ec-scan.ps1` | ACPI-Tabellen (aus `HKLM\HARDWARE\ACPI`) nach EC-Regionen, `_Qxx` und WMI-`_WDG` durchsuchen |

`ec-monitor.ps1` und `ec-snapshots.ps1` brauchen für die CPU-Temperatur `LibreHardwareMonitorLib.dll` (Parameter `-LhmDir`).
