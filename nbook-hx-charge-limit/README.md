# Nbook HX: Akku-Ladegrenze über eine schaltbare Steckdose (Node-RED)

## Problem
Weder BIOS noch EC-Firmware des Nbook HX (Platine **EM_APX938_V2.0**, BIOS **AMI ARB938_V00.26NE2**) bieten eine
Ladegrenze. Am Netz steht der Akku dauerhaft auf 100 %, was ihn schneller altern lässt. Windows hat keine eigene Ladegrenze,
und die ACPI-/WMI-Schnittstellen des Geräts haben keine Methode dafür (geprüft: `root\wmi` enthält nur `AMD_ACPI` und
die Standard-Akkuklassen).

## Lösung
Das Netzteil hängt an einer im LAN schaltbaren Steckdose. Ein Agent auf dem Laptop meldet den Akkustand an Node-RED,
Node-RED schaltet die Steckdose:

| Zustand | Steckdose |
|---|---|
| Netz und Akku ≥ obere Grenze (Standard 80 %) | **aus**: der Laptop läuft auf Akku („Ladepause“) |
| Akku und Akku ≤ untere Grenze (Standard 75 %) | **an**: lädt wieder bis zur oberen Grenze |
| dazwischen | bleibt, wie sie ist (Hysterese) |
| obere Grenze = 100 | immer an (keine Grenze, z. B. vor einer Reise) |

Der Akku pendelt so zwischen 75 und 80 %. Diese kleinen Ladezyklen schonen ihn deutlich mehr als dauerhaft 100 %.

```
charge-limit.ps1 (SYSTEM)  --POST /nbook-hx/charge {percent, ac, want, ...}-->  Node-RED  --HTTP-->  Steckdose
       alle 20 s prüfen, bei Änderung sofort, sonst jede Minute als Heartbeat         Watchdog: ohne Heartbeat -> aus
```

### Agent ([`charge-limit.ps1`](charge-limit.ps1))
- Läuft als SYSTEM aus der Aufgabe `\NbookHxChargeLimit\Agent` (Start beim Hochfahren, läuft bis zum Herunterfahren,
  Neustart bei Absturz). Auch vor der Anmeldung aktiv.
- Liest Akkustand und Stromquelle (`GetSystemPowerStatus`), entscheidet, schickt `want: on|off` an Node-RED. Bei einer
  Änderung sofort, sonst jede Minute (Heartbeat). Kein Treiber, kein EC-Zugriff.
- Schreibt `state.json` (für Statusanzeige und Bildwiederholrate) und `charge-limit.log` in `C:\ProgramData\NbookHxChargeLimit`.
- Konfiguration `config.json` (Node-RED-URL, Token, Grenzen) liest er in jeder Runde neu. Die Datei ist nur für
  SYSTEM und Administratoren lesbar, weil sie den Token enthält.
- Ist Node-RED nicht erreichbar (unterwegs), steht das einmal im Log und der Laptop lädt normal.

### Node-RED ([`node-red-flow.json`](node-red-flow.json))
Ein eigener Tab „Nbook HX Ladegrenze“:
- `POST /nbook-hx/charge`: prüft den Token (Header `X-Nbook-Token`), schaltet die Steckdose bei einer Änderung und
  zusätzlich alle 5 min, falls sie jemand von Hand umgeschaltet hat. Antwort `{ok, plug}`.
- **Watchdog** (jede Minute): Kommt `WATCHDOG_MIN` Minuten (Standard 10) keine Meldung, ist der Laptop aus, im
  Ruhezustand oder unterwegs. Dann gilt `WATCHDOG_ACTION`:
  - `off` (Standard): kein Laden auf 100 % im ausgeschalteten Zustand. Beim nächsten Start schaltet der Agent die
    Steckdose wieder ein, wenn der Akku unter der unteren Grenze liegt.
  - `on`: der Laptop hat nie ohne Strom zu kämpfen, lädt aber ausgeschaltet bis 100 %.
  - `keep`: nichts tun.
- `uninstall.ps1` meldet ein letztes `on` mit `final: true`; danach bleibt der Watchdog still.

## Einrichtung

### 1. Node-RED
1. Menü → Import → `node-red-flow.json` → Deploy noch **nicht** drücken.
2. Doppelklick auf den Tab „Nbook HX Ladegrenze“ → *Environment Variables* setzen:

   | Variable | Shelly Plus/Gen2/Gen3 | Shelly Gen1 (Plug S) | Tasmota |
   |---|---|---|---|
   | `PLUG_ON_URL` | `http://<ip>/rpc/Switch.Set?id=0&on=true` | `http://<ip>/relay/0?turn=on` | `http://<ip>/cm?cmnd=Power%20On` |
   | `PLUG_OFF_URL` | `http://<ip>/rpc/Switch.Set?id=0&on=false` | `http://<ip>/relay/0?turn=off` | `http://<ip>/cm?cmnd=Power%20Off` |

   `TOKEN` = der Token, den `install.ps1` ausgibt. Andere Steckdosen (Home Assistant, MQTT, Zigbee) lassen sich anbinden,
   indem man den Knoten „Steckdose schalten“ ersetzt; die Nachricht trägt `msg.want = "on" | "off"`.
3. Deploy. Der Port von Node-RED (Standard 1880) muss vom Laptop aus erreichbar sein.

### 2. Laptop (als Administrator)
Am einfachsten in **Nbook HX Control**: Gruppe „Akku-Ladegrenze“ → Grenzen eintragen → „Einschalten“.
Der Token steht danach im Tab „Protokoll“. Oder direkt:
```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1                                   # 80/75 %, Node-RED 192.168.66.99:1880
powershell -ExecutionPolicy Bypass -File .\install.ps1 -MaxPercent 85 -MinPercent 80     # andere Grenzen, Token bleibt
powershell -ExecutionPolicy Bypass -File .\install.ps1 -NodeRedUrl http://192.168.66.99:1880/nbook-hx/charge
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Token none                       # ohne Token
```
Erneutes Ausführen (in der App: „Übernehmen“) ändert die Grenzen, URL und Token bleiben erhalten.

Prüfen: `status.ps1` (Aufgabe, Agent, Node-RED, Akkustand, letzte Logzeilen); ohne Senden: `charge-limit.ps1 -Once -DryRun`.

### Entfernen (als Administrator)
```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1    # meldet Node-RED vorher "Steckdose an"
```
Den Tab in Node-RED danach von Hand löschen.

## Zusammenspiel mit den anderen Fixes
- **Bildwiederholrate:** Während einer Ladepause läuft der Laptop technisch auf Akku. Damit das Display nicht bei jedem
  Zyklus zwischen 165 und 60 Hz wechselt (und kurz schwarz wird), zählt eine Ladepause dort als Netz.
  `refresh-rate-power.ps1` liest dafür `state.json` (nur wenn jünger als 2 min). Ändert sich die Pause ohne Wechsel der
  Stromquelle, startet der Agent die Prüfung der Bildwiederholrate selbst. Damit die installierte Kopie das kann, die
  Bildwiederholrate in Nbook HX Control einmal mit „Übernehmen“ neu installieren.
- **Energieeinstellungen:** In einer Ladepause gelten die Akku-Werte des Energieplans, also auch „Ruhezustand nach 30 min“
  bei Leerlauf. Das ist unkritisch: Im Ruhezustand verbraucht der Laptop praktisch nichts, nach dem Aufwachen übernimmt der Agent wieder.

## Risiken und Grenzen
- Steckt man den Laptop während einer Ladepause von Hand ab, hält er das bis zur unteren Grenze für eine Pause
  (Display bleibt bei 165 Hz). Danach fordert er „an“ und behandelt es als normalen Akkubetrieb.
- Ohne Node-RED oder Steckdose (Ausfall, unterwegs) lädt der Laptop wie bisher bis 100 %. Es geht nie Strom verloren,
  außer der Watchdog hat die Steckdose bei ausgeschaltetem Laptop abgeschaltet und der Agent startet nicht. Dann lädt
  der Laptop nicht, bis man die Steckdose von Hand einschaltet.
- Der Endpunkt in Node-RED ist nur durch den Token geschützt und für das LAN gedacht, nicht für das Internet.
- Windows meldet den Akkustand in ganzen Prozent und erst nach einer Weile genau; die Grenzen sind auf ±1–2 % genau.
