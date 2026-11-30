# Nbook HX: Lüfter hängen nach dem Aufwachen (EC Wake Fix)

## Gerät
- Notebook „Nbook HX“, Platine **EM_APX938_V2.0**, BIOS **AMI ARB938_V00.26NE2** (18.12.2024)
- AMD Ryzen 9 6900HX / Radeon 680M, Windows 11 (VBS/HVCI aktiv)

## Problem
Nach dem Aufwachen aus **Modern Standby** (und laut Nutzerbeobachtung auch aus dem Ruhezustand) regeln die Lüfter nicht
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

1. 5 s und 45 s nach dem Aufwachen wird EC-RAM `0x40` gelesen (ACPI-EC-Protokoll, Befehl 0x80).
2. **Nur wenn `0x40 = 0x00`** (Hängerzustand) holt es `_REG` nach: `0x11 → 0x40` (Befehl 0x81), danach Befehl `0x86`.
3. Sonst wird nichts geschrieben. Jede Prüfung wird protokolliert in `C:\ProgramData\EcWakeFix\ec-wake-fix.log`.

Andere Schreibzugriffe als diese beiden sind im Code gesperrt.

### Live-Anzeige der Lüfter (`fan-monitor.ps1`)
[`fan-monitor.ps1`](fan-monitor.ps1) liest alle 2 s Drehzahl von Lüfter 1 (`0x76/0x77`) und Lüfter 2 (`0x79/0x7A`),
die EC-Temperatur (`0x70`) und `0x40` und gibt je Messung eine JSON-Zeile aus. Es ist **nur lesend** (Befehl 0x80).
Die Oberfläche [../nbook-hx-control](../nbook-hx-control/) startet es für ihre Live-Anzeige. Einzeltest als Administrator:
`powershell -ExecutionPolicy Bypass -File .\fan-monitor.ps1 -Once`.
- Es startet `inpoutx64` nur, solange es läuft, setzt den Starttyp sofort wieder auf *deaktiviert* und stoppt den Treiber am Ende.
- Das Geräte-Handle ist nur während einer Messung offen. Alle EC-Zugriffe (Monitor und Fix) laufen über den Mutex
  `Global\NbookHxEcAccess`. Der Fix hält ihn für seine ganze Prüfung und hat Vorrang; der Monitor wartet höchstens 100 ms
  und lässt die Messung sonst aus.
- **Nach einem Update** dieses Ordners einmal `install.ps1` ausführen (in der App: EC Wake Fix aus- und wieder einschalten),
  damit die Kopie in `C:\ProgramData\EcWakeFix\` den Mutex ebenfalls nutzt.

### Voraussetzung
- Der Kernel-Treiber **`inpoutx64.sys`** (InpOutx64 von Highresolution Enterprises, signiert „Red Fox UK Limited“) muss
  als Dienst `inpoutx64` installiert sein. Er ist **nicht** Teil dieses Repos. Auf dem Testgerät war er vom Hersteller vorinstalliert.
- Das Skript startet den Treiber nur für die Dauer einer Prüfung (wenige Sekunden) und setzt ihn danach wieder auf *deaktiviert*.

### Installation (als Administrator)
```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```
Legt `C:\ProgramData\EcWakeFix` an (nur SYSTEM/Administratoren dürfen schreiben, weil das Skript als SYSTEM läuft)
und registriert die Aufgabe. Probelauf: `Start-ScheduledTask -TaskName 'EC Wake Fix'`, dann das Protokoll ansehen.
Im fehlerfreien Zustand steht dort „kein Haenger, nichts getan“.
Prüfen (nur lesend, als Administrator): `status.ps1` zeigt Aufgabe, Skript, `inpoutx64` und die letzten Protokollzeilen;
`status.ps1 -AsJson` liefert das maschinenlesbar für die Oberfläche [../nbook-hx-control](../nbook-hx-control/).

### Entfernen (als Administrator)
```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1
```

## Risiken
- `inpoutx64.sys` gilt als **verwundbarer Treiber**: Solange er läuft, kann jeder Prozess mit Adminrechten Ports und
  physischen Speicher ansprechen. Der Fix hält dieses Fenster auf wenige Sekunden pro Aufwachen klein.
- Der Fix schreibt in den EC: nur dieselben Werte, die die Firmware beim Start selbst setzt, und nur im erkannten Hängerzustand.
  Falls der EC sich trotzdem merkwürdig verhält: herunterfahren, Netzteil kurz trennen, neu starten.
- Unter aktivem HVCI liefert der MMIO-Weg (EC-RAM bei `0xFEFF0400`) über inpoutx64 nur Nullen. Deshalb nutzt der Fix die Ports 0x62/0x66.
  Gleichzeitige Zugriffe von Windows können einzelne Lesungen stören. Das Skript wiederholt sie und bricht im Zweifel ohne Schreiben ab.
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
