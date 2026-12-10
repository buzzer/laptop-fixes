# Nbook HX: Bildschirm aus ohne Standby (Energieeinstellungen)

## Gerät
- Notebook „Nbook HX“, Platine **EM_APX938_V2.0**, BIOS **AMI ARB938_V00.26NE2**
- AMD Ryzen 9 6900HX / Radeon 680M (8 GB fest reserviert, Rest aus dem gemeinsamen Arbeitsspeicher), 2 × 16 GB DDR5
- Windows 11 Pro 26H2 (Build 26300), Energieschema „Ausbalanciert“, Modern Standby (kein S3), Schnellstart aus

## Problem
Lange Aufgaben ohne Eingabe (z. B. opencode mit LM Studio als lokalem Server) brechen ab, sobald der Bildschirm ausgeht.
Am 29.11.2026 sah das aus wie ein Absturz von LM Studio: Das Log endet nach einem Ladevorgang um 16:43, die opencode-Session
war unterbrochen, LM Studio wurde von Hand neu gestartet. Es gab keinen Crash-Dump und keinen WER-Bericht.

„Energie sparen nach“ stand bereits auf *Nie* (Maßnahme `NoIdleSleep` in [../nbook-hx-stability](../nbook-hx-stability/)).

## Ursache
- Bei **Modern Standby** (S0 Low Power Idle) gibt es keinen getrennten Zustand „nur Bildschirm aus“: Das Bildschirm-Zeitlimit
  (`SUB_VIDEO/VIDEOIDLE`, hier 3 min) schickt das ganze System in den Standby. Desktop-Programme werden eingefroren,
  lokale Verbindungen (opencode → `127.0.0.1:1234`) brechen ab.
- Beleg im Systemprotokoll, Kernel-Power **506** um 17:19:37: „Das System wechselt in den modernen Standbymodus,
  Grund: Idle Timeout“ (`Reason=12`, `LidOpenState=true`), Ende mit Kernel-Power **507** um 17:52:50.
- Die Firmware bietet **kein S3** (`powercfg /a`: S1–S3 „von der Systemfirmware nicht unterstützt“). Ohne Modern Standby
  bleibt daher nur der Ruhezustand.

## Maßnahmen
| Maßnahme (`-Measures`) | Was | Vorher (29.11.) | Nachher |
|---|---|---|---|
| `NoModernStandby` | `HKLM\SYSTEM\CurrentControlSet\Control\Power\PlatformAoAcOverride = 0` (DWORD) | nicht gesetzt | `0`, nach Neustart ist Modern Standby aus |
| `DisplayTimeout` | Bildschirm ausschalten nach (`SUB_VIDEO/VIDEOIDLE`) | Netz 3 min, Akku 3 min | Netz 3 min, Akku 3 min (`-DisplayAcMinutes`/`-DisplayDcMinutes`) |
| `HibernateIdle` | Ruhezustand nach (`SUB_SLEEP/HIBERNATEIDLE`) | Netz 180 min, Akku `0x7fffffff`* | **Netz nie**, **Akku 30 min** (`-HibernateAcMinutes`/`-HibernateDcMinutes`) |
| `EnergySaver` | Energiesparmodus ab Akkustand (`SUB_ENERGYSAVER/ESBATTTHRESHOLD`, nur Akku-Wert) | Akku 100 % (= immer)** | **Akku 73 %** (`-EnergySaverDcPercent`, 0 = nie, 100 = immer) |
| `UsbWake` | Wecken aus dem Ruhezustand durch Geräte (`MSPower_DeviceWakeEnable`, wie im Geräte-Manager) | USB-LAN-Adapter, Fingerabdruckleser, Touchpad, 2 × USB4-Router, WLAN durften wecken*** | **dürfen nicht wecken**, die Power-Taste weckt weiterhin |

\*\*\* Hintergrund: [../nbook-hx-stability/analysis/USB-Aufwachen.md](../nbook-hx-stability/analysis/USB-Aufwachen.md). Die
Geräte werden über die Hardware-ID gefunden, nicht angesteckte übersprungen. Steckt ein Gerät später an einem anderen
Anschluss, kann Windows es neu anlegen; dann zeigt `status.ps1` wieder „an“ und die Maßnahme muss erneut eingeschaltet werden.

\* Gelesen nach dem Neustart mit `PlatformAoAcOverride = 0`. Der Wert vor dem Abschalten von Modern Standby wurde nicht erfasst.

\*\* Gelesen am 10.12.2026. Mit „immer“ schaltet Windows den Energiesparmodus bei jedem Akkubetrieb ein: Display von 100 auf
70 % gedimmt (Gewichtung `ESBRIGHTNESS` = 70 %), Hintergrundaktivität gedrosselt. Mit der Ladegrenze
([../nbook-hx-charge-limit](../nbook-hx-charge-limit/)) läuft der Laptop in jeder Ladepause zwischen 75 und 80 % auf Akku;
das Display wurde dabei 2 s nach dem Abschalten der Steckdose dunkler und beim Laden wieder heller. Die Schwelle 73 % liegt
knapp unter der unteren Ladegrenze, Ladepausen bleiben damit unberührt. Bei anderen Ladegrenzen die Schwelle mitziehen.

Zwischenschritt am 29.11.: Das Bildschirm-Zeitlimit am Netz stand kurz auf 30 min, damit das System seltener in den Standby
geht. Mit `NoModernStandby` ist das unnötig und wurde wieder auf 3 min gesetzt.

## Installation (als Administrator, Windows PowerShell 5.1)
```powershell
powershell -ExecutionPolicy Bypass -File .\apply.ps1 -WhatIf     # nur anzeigen
powershell -ExecutionPolicy Bypass -File .\apply.ps1             # alle Maßnahmen
powershell -ExecutionPolicy Bypass -File .\apply.ps1 -Measures HibernateIdle -HibernateDcMinutes 60
powershell -ExecutionPolicy Bypass -File .\status.ps1            # prüfen (nur lesend, ohne Administrator)
```
`apply.ps1` ist idempotent und merkt sich beim ersten Lauf die Ausgangswerte in `C:\ProgramData\NbookHxPower\state.json`.
Danach **neu starten** (nur für `NoModernStandby` nötig). Die Zeitlimits gelten für das aktive Energieschema.
`status.ps1 -AsJson` liefert den Status maschinenlesbar; die Oberfläche [../nbook-hx-control](../nbook-hx-control/) nutzt das.

> Auf dem Analysegerät wurden die Werte am 29.11. von Hand gesetzt (`reg add …PlatformAoAcOverride`, `powercfg /change
> monitor-timeout-ac 3`, `hibernate-timeout-ac 0`, `hibernate-timeout-dc 30`). Ein späterer `apply.ps1`-Lauf speichert dort
> die bereits geänderten Werte als „Ausgangswerte“. Zurück zum Ausgangszustand von Hand:
> `reg delete "HKLM\SYSTEM\CurrentControlSet\Control\Power" /v PlatformAoAcOverride /f`, `powercfg /change hibernate-timeout-ac 180`, Neustart.

## Entfernen (als Administrator)
```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1                       # alles, was apply.ps1 geändert hat
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1 -Measures NoModernStandby
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1 -RemoveState          # zusätzlich Ausgangswerte löschen
```
Modern Standby ist erst nach einem Neustart wieder aktiv.

## Test (29.11.2026)
| Prüfung | Ergebnis |
|---|---|
| `powercfg /a` vor der Änderung | verfügbar: „Standby (S0 Niedriger Energiestand – Leerlauf) Netzwerk verbunden“, Ruhezustand |
| `powercfg /a` nach Neustart | verfügbar: nur **Ruhezustand**. S0: „Dieser Standbyzustand wird von der Systemfirmware nicht unterstützt“ |
| `status.ps1` | alle Zeilen `OK`: Override 0, Bildschirm Netz/Akku 180 s, Ruhezustand Netz 0 / Akku 1800 s, Deckel und Power-Taste Ruhezustand, S0 nicht verfügbar |

Der Schalter wird von Build 26300 also noch ausgewertet. Offen: Langzeittest mit ausgeschaltetem Bildschirm während einer
opencode-Session.

### Deckel zuklappen (29.11.2026, Akku)
Einstellung (`powercfg /qh SCHEME_CURRENT SUB_BUTTONS LIDACTION`, versteckt): **Ruhezustand** (Index 2) am Netz und auf Akku.
Die Power-Taste (`PBUTTONACTION`) steht ebenfalls auf Ruhezustand. Test mit einem Zeitstempel-Protokoll alle 2 s:

| Zeit | Ereignis |
|---|---|
| 19:36:47 | Deckel zu (Kernel-Power 566, Sitzung 0 → 1, `Reason=17`) |
| 19:36:48 | Kernel-Power **42** „Das System wird in den Standbymodus versetzt“, `TargetState=5 EffectiveState=5` (= S4, Ruhezustand) |
| 19:36:49 | letzter Zeitstempel vor der Lücke |
| 19:43:55 | Start aus dem Ruhezustand (Kernel-Boot, Starttyp `0x2`), Zeitstempel laufen weiter (Lücke 426 s) |
| 19:43:56 | Power-Troubleshooter 1, `TargetState=5` |
| 19:43:59 | Bildwiederholrate: `Aufwachen-PT1` und `Entsperren` laufen, 60 Hz = Soll |
| 19:44:06 | EC Wake Fix: **Hänger erkannt** (`0x40=0x00`) und behoben, danach Lüfter 55/71 |

Ergebnis: Zuklappen führt sofort (ca. 1 s) in den **Ruhezustand**, nicht in einen Standby. Kein Weiterlaufen im zugeklappten
Zustand. Die Lüfter hängen auch nach dem Ruhezustand, der EC Wake Fix korrigiert das wie nach Modern Standby.

## Risiken
- **Kein Standby mehr.** „Energie sparen“ im Startmenü kann keinen Standby mehr auslösen. Deckel und Power-Taste schicken
  das Gerät in den **Ruhezustand** (getestet, siehe oben). Das Aufwachen dauert damit länger als aus dem Standby, und
  laufende Programme wie LM Studio werden mit angehalten. Wer den Deckel auf „Nichts unternehmen“ stellt, hat ein
  zugeklappt weiterlaufendes Gerät, das in der Tasche warm wird.
- Höherer Verbrauch auf Akku bei ausgeschaltetem Bildschirm, bis nach 30 min der Ruhezustand greift.
- Andere Fixes: In [../nbook-hx-refresh-rate-power](../nbook-hx-refresh-rate-power/) feuert die Aufgabe `Aufwachen-KP507`
  nicht mehr (kein Modern Standby). `Aufwachen-PT1`, `Anmeldung` und `Entsperren` decken das Aufwachen aus dem Ruhezustand ab.
  [../nbook-hx-ec-fan-wake](../nbook-hx-ec-fan-wake/) reagiert ebenfalls auf Power-Troubleshooter 1 und bleibt nötig,
  weil die Lüfter auch nach dem Ruhezustand hängen.
- `PlatformAoAcOverride` ist nicht offiziell dokumentiert. Ein Windows-Feature-Update kann den Schalter ignorieren oder
  entfernen. Nach Updates `status.ps1` prüfen.
- Nur für dieses Gerät mit diesem BIOS und diesem Windows-Stand getestet.
