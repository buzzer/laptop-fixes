# EC-Registerkarte Nbook HX (EM_APX938_V2.0, BIOS ARB938_V00.26NE2)

Stand 2026-11-29. Quelle: dekompilierte DSDT (iasl 20260408, Tabellen nicht im Repo) und Port-Dumps über das ACPI-EC-Protokoll
(Befehl 0x80 über Port 0x66, Daten über Port 0x62, nur lesend).
Die EC-Seite 0x00–0xFF ist zusätzlich als MMIO bei 0xFEFF0400 eingeblendet (ACPI-Region `ECMM`). Unter aktivem HVCI
liefert inpoutx64 dort aber nur Nullen.

**Belegt** = aus der DSDT und durch Abgleich mit Windows bestätigt. **Hypothese** = nur aus Dumps unter verschiedener Last abgeleitet.

## Belegt

| Offset | Name (DSDT) | Bedeutung | Beispiel |
|---|---|---|---|
| 0x7C | PWMD | Leistungsmodus, den die Firmware in `E00A` (MrdPowerMode) an den EC meldet: 0/1/2 | 0x02 |
| 0x80 | ECWR | Bit 0 = Netzteil, Bit 1 = Akku vorhanden, Bit 3 = USB-C-Netzteil | 0x02 (Akku) |
| 0x84–0x85 | B1DC | Design-Kapazität in mAh | 0x0EA6 = 3750 |
| 0x86–0x87 | B1FV | Design-Spannung in mV | 0x3C28 = 15400 |
| 0x8C | B1ST | Akkustatus (Bit 0 = entlädt) | 0x01 |
| 0x8D–0x8E | B1CR | Strom in mA | ~0x03AF |
| 0x91–0x92 | B1VT | Spannung in mV, deckt sich mit Windows (±0,1 V) | 0x3A6F = 14959 |
| 0x93 | BPCN | Ladestand in %, deckt sich mit Windows | 0x3A = 58 |
| 0x6A | TBAT | Akkutemperatur in °C | 0x1F = 31 |
| 0x67–0x68 | CHGR | Ladestrom (**nie schreiben**) | |

## Hypothesen aus dem Lasttest (Akkubetrieb, PWMD = 2)

| Offset | Leerlauf | Last | 45 s danach | Vermutung |
|---|---|---|---|---|
| 0x70 (TSRC) | 0x26 = 38 | 0x36 = 54 | 0x28 = 40 | Temperatur, nach der der EC regelt (CPU?), °C |
| 0x62 (TSR2), 0x72 | 33 | 34 | 35 | zweiter Temperatursensor (Platine/Umgebung?), °C |
| 0x6F | 36 | 41 | 39 | weiterer Temperatursensor?, °C |
| **0x4B (FNS1)** | 0x37 = 55 | 0x4A = 74 | 0x39 = 57 | **Lüfter 1, Tastgrad in %?** |
| **0x4D** | 0x47 = 71 | 0x5E = 94 | 0x4A = 74 | **Lüfter 2, Tastgrad in %?** (nicht in der DSDT definiert) |
| 0x4F (FNS2) | 0 | 0 | 0 | unbenutzt? |
| **0x76–0x77** (Big Endian) | 2020 | 2510 | 1989 | **Lüfter 1, Drehzahl in U/min?** |
| **0x79–0x7A** (Big Endian) | 2173 | 2698 | 2207 | **Lüfter 2, Drehzahl in U/min?** |

## Standby-Test 2026-11-29 (`data/standby-test.csv`)
- Modern Standby ca. 43 s, danach 90 s Last, später zusätzlich Netzteil eingesteckt (ECWR 2 → 3, CPU bis 49 W).
- **TSRC folgt Tctl auf ±1 °C.** Der EC bekommt die CPU-Temperatur also auch nach dem Aufwachen korrekt.
- Lüfter nach dem Aufwachen: Rampe 22 → 55 (FNS1) in ca. 18 s, danach **fest bei FNS1 ≈ 55–57 / 0x4D ≈ 70–74 / ≈ 2000 und ≈ 2200 U/min**,
  von 59 °C bis **96 °C** unverändert, auch nach dem Netzteilwechsel (dabei hat `_Q0A` → `_PSR` → `E00A` PWMD neu auf 2 gesetzt).
- Vergleich vor dem Standby (12:06, Akku, PWMD = 2): schon bei 54 °C FNS1 = 74 / 0x4D = 94 / 2510 und 2698 U/min.
- **Deutung:** Nach dem Aufwachen bleibt die Lüfterkurve des EC auf ihrer ersten Stufe stehen, obwohl die Temperatur ankommt.
  PWMD neu auf denselben Wert zu setzen hilft nicht. Noch zu prüfen: Kaltstart als Gegenprobe, Moduswechsel über SetOemPowerSwitch.
- 0x4B/0x4D sind damit sehr wahrscheinlich Tastgrade (Rampe in Schritten von ca. 6), 0x76/0x79 die zugehörigen Drehzahlen.

## Moduswechsel-Test 2026-11-29 (`data/modus-test.csv`)
- Ausgangslage: EC hing noch vom vorigen Standby. Lüfter bei 42 °C schon auf 55/70 % (vor dem ersten Standby bei 38 °C aus).
- Zweiter Standby, danach 240 s Last am Netzteil (ca. 35 W). `SetOemPowerSwitch(0)` → PWMD = 1, 60 s später `SetOemPowerSwitch(2)` → PWMD = 2.
- **Die WMI-Methode wirkt:** PWMD wechselt sichtbar 2 → 1 → 2. Die CPU-Leistung bleibt aber gleich (~35 W).
- **Die Lüfter bleiben unverändert** bei 56–57 / 73 % und ≈ 2000 / 2200 U/min, von 49 °C bis 83 °C und wieder zurück auf 52 °C.
- **Folgerung:** Die hängende Lüfterstufe hängt nicht an PWMD. Moduswechsel über die Firmware eignen sich nicht als Workaround.

## Kaltstart-Gegenprobe 2026-11-29 (`data/kaltstart-test.csv`)
- Herunterfahren mit Netzteil-Trennung, danach ohne Standby 240 s Last am Netzteil (~34 W), also gleiche Bedingungen wie im Moduswechsel-Test.
- **Die Lüfterkurve arbeitet in Stufen** (0x4B / 0x4D / U/min 1 / U/min 2):
  56/74/≈1990/≈2210 → 66/82/≈2300/≈2410 → 73/95/≈2500/≈2720 → 85/103/≈2800/≈2890 → 101/121/≈3190/≈3280 → 117–118/135–137/≈3590/≈3530.
  Bei 70 °C und 34 W pendelt sie sich bei **≈ 3590 / 3530 U/min** ein. Beim Abkühlen geht sie wieder stufenweise auf 56/74 zurück.
- Werte über 100 zeigen: 0x4B/0x4D sind **keine Prozentwerte**, sondern Stufen- oder Stellwerte (vermutlich PWM-Rohwerte).
- **Vergleich bei gleicher Leistung (~34–35 W):** nach Kaltstart 70 °C bei ≈ 3590 U/min; im Hängerzustand 83 °C bei ≈ 2000 U/min.
- **Befund bestätigt:** Nach Modern Standby friert der EC auf der untersten aktiven Stufe ein (56/74). Ein Kaltstart behebt das.
  TSSR (0x66) wechselt zwischen 0, 1, 3, 11 und 15 und eignet sich nicht als Anzeige für den Hänger.

## Vollständiger Vergleich fehlerfrei gegen Hänger (`data/snapshots.csv`, 0x00–0xBF)
Bytes, die in jedem Zustand konstant sind, sich aber zwischen den Zuständen unterscheiden:

| Byte | fehlerfrei | Hänger | Bedeutung |
|---|---|---|---|
| **0x40** | **0x11** | **0x00** | `SSD1` (Bits 0–3) und `SSD2` (Bits 4–7). **Nur `H_EC._REG` schreibt sie** (SSD1 = 1, SSD2 = 1/0 je nach M009(9)), und das nur, wenn Windows den EC-Treiber beim Start verbindet. |
| 0x66 | 15 | 0 | TSSR. In früheren Messreihen in beiden Zuständen wechselnd, kein verlässlicher Hinweis. |
| 0x88–0x89 | 3564 | 3603 | B1FC, die gelernte volle Akkukapazität. Ohne Bezug zum Fehler. |

`_REG` macht außerdem `ECCP = 0x86`, schickt also den EC-Befehl 0x86 an Port 0x66 (herstellerspezifisch, vermutlich „OS bereit / ACPI-Modus“).
Andere Stellen in DSDT und SSDTs schreiben `SSD1`/`SSD2` oder senden 0x86 nicht.

**Hypothese:** Während Modern Standby oder Ruhezustand setzt der EC 0x40 auf 0 zurück. Beim Aufwachen läuft `_REG` aber nicht erneut,
und der EC bleibt ohne „OS bereit“-Flag in einem Notbetrieb mit fester Lüfterstufe. Ein Kaltstart führt `_REG` aus und behebt es.
Das deckt sich mit allen Beobachtungen (Fehler nach S0ix **und** S4, Behebung nur durch Kaltstart).

## Schreibtest 1: 0x11 → EC[0x40] (`data/osready-write.log`, `data/osready-test.csv`)
- 14:13:59 im Hängerzustand: 0x40 vorher 0x00 ×3, nachher 0x11 ×3. Der EC behält den Wert (im ganzen Test 17 = 0x11).
- **Kein Effekt auf die Lüfter:** Unter Last bis 79 °C bei 37 W fest 58/73 und ≈ 2000/2210 U/min, auch beim Abkühlen unverändert.
- **Folgerung:** 0x40 allein ist nur ein Symptom des fehlenden `_REG`, nicht der Schalter. Offen bleibt der zweite Teil von `_REG`: der EC-Befehl 0x86.

## Schreibtest 2: EC-Befehl 0x86 (`data/cmd86.log`, `data/cmd86-test.csv`) – **Lösung**
- 14:23:51 im Hängerzustand (0x40 bereits 0x11): 0x86 an Port 0x66 gesendet. IBF wurde frei, keine Antwort (OBF blieb 0).
- 0,5 s später **Lüfter bei 36 °C auf 0/0** (im Hänger fest 58/73). TSSR (0x66) zählt wieder (0 → 1 → 3).
- Unter Last (~35 W) wieder die volle Stufenkurve: 3 → 15 → 33 → 51 → 71 → 90 → 110 → 119/130–137, **≈ 3580/3550 U/min, CPU 68 °C**
  (im Hänger bei gleicher Leistung 83 °C). Beim Abkühlen gehen die Stufen zurück. Gleiches Verhalten wie nach einem Kaltstart.
- **Ursache:** Dem EC fehlt nach dem Aufwachen der Befehl 0x86, den nur `_REG` beim Systemstart sendet.

## Automatischer Workaround „EC Wake Fix“ (Ordner `../`)
- Geplante Aufgabe als SYSTEM, ausgelöst durch Kernel-Power 507 (Modern Standby) und Power-Troubleshooter 1 (auch Ruhezustand).
- Skript `C:\ProgramData\EcWakeFix\ec-wake-fix.ps1` (Ordner nur für SYSTEM/Administratoren beschreibbar), Protokoll `ec-wake-fix.log` daneben.
- Prüft 5 s und 45 s nach dem Aufwachen EC[0x40]. ~~Nur wenn 0x40 = 0x00:~~ 0x11 → 0x40, dann Befehl 0x86, also wie `_REG`.
  (Stand 2026-11-29; seit 2026-11-30 geändert, siehe unten.)
- **Ruhezustand-Test 2026-11-30 (über PawnIO):** Aufwachen 15:25:51 (Power-Troubleshooter 1). Beide Prüfungen lasen
  0x40 = 0x11 und schrieben nichts. Lüfterstufen 51/51, dann fest 58/76: **Hänger trotz 0x40 = 0x11.** Deckt sich mit
  Schreibtest 2 (Hänger bei 0x40 = 0x11). 0x40 ist kein verlässliches Merkmal; TSSR (0x66) auch nicht (im Hänger 0 oder 15).
- **Seit 2026-11-30:** Der Fix setzt 0x11 → 0x40 nur bei 0x00, sendet 0x86 aber bei **beiden** Prüfungen **immer**.
- **Handstart im Hänger 2026-11-30** (`Start-ScheduledTask`, EC hing noch vom Ruhezustand um 15:25):
  - 15:54:10 Prüfung 1: 0x40 = 0x11, Stufen fest **58/76** → 0x86 ok.
  - 15:54:51 Prüfung 2: unter Last **96/114**, TSRC 74 °C, die Lüfter drehen hoch → 0x86 ok → danach 98/116.
  - **0x86 löst den Hänger auch bei 0x40 = 0x11.** Ein zweites 0x86 an den laufenden EC bleibt **ohne Nebenwirkung**:
    kein Einbruch der Stufen, die Regelung läuft weiter.
- **Ruhezustand mit neuem Fix 2026-11-30:** Kernel-Power 42 um 15:57:01, Aufwachen 15:57:04, Power-Troubleshooter 1 um 15:58:00.
  - 15:58:08 Prüfung 1: 0x40 = **0x00**, Stufen 49/48 → 0x11 → 0x40 ok, 0x86 ok.
  - 15:58:49 Prüfung 2: 0x40 = 0x11, 63/81 → 0x86 ok → 65/83. Die Lüfter regeln unter Last.
  - Nach demselben Ablauf stand 0x40 einmal auf 0x11 (15:25), einmal auf 0x00 (15:58). Das bestätigt, dass 0x40 kein Hängermerkmal ist.
- Entfernen: `..\uninstall.ps1` als Administrator.
- **Praxistest 2026-11-29:** Aufwachen 14:38:35 → 14:38:43 „Hänger erkannt; 0x11→0x40: ok; 0x86: ok“. Im Lasttest danach (`data/wakefix-test.csv`)
  Stufen 57 → 67 → 96 → 102–104/121–123, ≈ 3200/3300 U/min bei 67 °C und 35 W. Beim Abkühlen zurück auf 57/75. Treiber danach deaktiviert.

## Firmware-Logik (DSDT)
- `SetOemPowerSwitch` (WMI) → `WMAB` → Bits in `E00B` → `ADP1._PSR` → `E000` und `E00A`
- `E00A` setzt CPU-Leistungsgrenzen per `ALIB(0x0C)` und schreibt `PWMD`. Das passiert nur, wenn `POWF` = 1 ist.
  Bei einem USB-C-Netzteil unter 100 W oder einem Akkustand unter 20 % springt `E00A` früher zurück **ohne** `PWMD` zu schreiben.
- Ruhezustand: `_PTS(4)` setzt `E003`, `WFAG` und `CRMD` zurück. `_WAK` erzwingt `_PSR` über `ACDC = 0xFF`.
- Modern Standby: weder `_PTS` noch `_WAK`. `PWMD` wird nur durch die EC-Ereignisse `_Q0A`/`_Q0B` (Netzteilwechsel) neu gesetzt.
- Thermozone TZ01 (SSDC): nur `_TMP`/`_CRT` (110 °C)/`_PSL`. Kein `_PSV`, kein `_ACx`. Windows regelt die Lüfter also nicht.

## Lesen
```powershell
# als Administrator; startet inpoutx64 befristet und deaktiviert ihn danach wieder
powershell -ExecutionPolicy Bypass -File .\tools\ec-port-read.ps1 -Out .\data\<label>.txt -Label <label> -Passes 2 -From 0x40 -To 0x9F
```
Einzelne Zeitüberschreitungen (`??`) sind normal, wenn Windows gleichzeitig auf den EC zugreift. Nach 8 Zeitüberschreitungen bricht das Skript ab.
