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
charge-limit.ps1 (SYSTEM)  --HTTPS POST /nbook-hx/charge {percent, ac, want, ...}-->  Node-RED  --MQTT/Zigbee2MQTT-->  Zigbee-Steckdose
       alle 20 s prüfen, bei Änderung sofort, sonst jede Minute als Heartbeat             Watchdog: ohne Heartbeat -> aus
```

### Agent ([`charge-limit.ps1`](charge-limit.ps1))
- Läuft als SYSTEM aus der Aufgabe `\NbookHxChargeLimit\Agent` (Start beim Hochfahren, läuft bis zum Herunterfahren,
  Neustart bei Absturz). Auch vor der Anmeldung aktiv.
- Liest Akkustand und Stromquelle (`GetSystemPowerStatus`), entscheidet, schickt `want: on|off` an Node-RED. Bei einer
  Änderung sofort, sonst jede Minute (Heartbeat). Kein Treiber, kein EC-Zugriff.
- Schreibt `state.json` (für Statusanzeige und Bildwiederholrate) und `charge-limit.log` in `C:\ProgramData\NbookHxChargeLimit`.
- Konfiguration `config.json` (Node-RED-URL, Token, Grenzen) liest er in jeder Runde neu. Die Datei ist nur für
  SYSTEM und Administratoren lesbar, weil sie den Token enthält.
- **Unterwegs:** Gesendet wird nur, wenn der Node-RED-Host auf eine Adresse im Heimnetz auflöst (`HomeNetwork`, Standard
  `192.168.66.0/24`; nur DNS, keine Verbindung). Sonst schickt der Agent nichts, prüft nur noch jede Minute und meldet
  „unterwegs“; der Laptop lädt normal. Zurück im Heimnetz sendet er in der nächsten Runde.
- **Fehler im Heimnetz** (Node-RED neu gestartet o. ä.): einmal im Log, neue Versuche nach 1, 2, dann alle 5 min. Ein neues
  Soll wird sofort gesendet.
- **Grenze während einer Pause angehoben** (z. B. vor einer Reise auf 100 %): Die Pause endet sofort, der Laptop lädt.
- **Ende einer Pause:** Die Pause gilt weiter, bis der Netzstrom wirklich zurück ist (höchstens 2 min). Sonst zeigte die
  Bildwiederholrate für die paar Sekunden, die die Steckdose braucht, kurz 60 Hz.

### Node-RED ([`node-red-flow.json`](node-red-flow.json))
Node-RED schaltet eine Zigbee-Steckdose (Xiaomi ZNCZ04LM) über Zigbee2MQTT:

```
Laptop-Agent --HTTPS POST /nbook-hx/charge--> Node-RED --MQTT--> Zigbee2MQTT --> Steckdose 0/Werkstatt/Nbook
```

| Topic | Richtung | Inhalt |
|---|---|---|
| `z2m/0/Werkstatt/Nbook/set` | Node-RED → Steckdose | Befehl `{"state":"ON"}` bzw. `{"state":"OFF"}`, nicht retained |
| `z2m/0/Werkstatt/Nbook` | Steckdose → Node-RED | Zustand und Energiezähler (`energy`, kWh) |

Ein eigener Tab „Nbook HX Ladegrenze“:
- `POST /nbook-hx/charge`: prüft den Token (Header `X-Nbook-Token`), sendet das Soll bei einer Änderung und zusätzlich
  alle 5 min. So wird auch Schalten an der Taste der Steckdose zurückgestellt. Antwort `{ok, plug}`.
- Im laufenden System (Repo `SmartHome`) geht der Befehl über den Tab *Device Control*, der ihn wiederholt, bis die
  Steckdose ihn bestätigt. Dort zeigt das Dashboard auch den Verbrauch pro Tag aus dem Energiezähler. Die Vorlage hier
  sendet direkt per MQTT und hat beides nicht.
- **Watchdog** (jede Minute): Kommt `WATCHDOG_MIN` Minuten (Standard 10) keine Meldung, ist der Laptop aus, im
  Ruhezustand oder unterwegs. Dann gilt `WATCHDOG_ACTION`:
  - `off` (Standard): kein Laden auf 100 % im ausgeschalteten Zustand. Beim nächsten Start schaltet der Agent die
    Steckdose wieder ein, wenn der Akku unter der unteren Grenze liegt.
  - `on`: der Laptop hat nie ohne Strom zu kämpfen, lädt aber ausgeschaltet bis 100 %.
  - `keep`: nichts tun.
- `uninstall.ps1` meldet ein letztes `on` mit `final: true`; danach bleibt der Watchdog still.

## Einrichtung

### 1. Node-RED und Zigbee2MQTT
1. **Zigbee2MQTT:** Die Steckdose `0/Werkstatt/Nbook` nennen (oder `PLUG_TOPIC` im Tab anpassen).
2. **Node-RED:** Menü → Import → `node-red-flow.json`. Im MQTT-Knoten den vorhandenen Broker wählen (in der Vorlage steht
   der Platzhalter `BROKER_ID`). Doppelklick auf den Tab → *Environment Variables* → `TOKEN` = der Token, den
   `install.ps1` ausgibt (leer = keine Prüfung). Deploy.
3. **Adresse für den Laptop:** `https://nr.home.rockel.cc/nbook-hx/charge` (HTTPS-Proxy Caddy vor Node-RED). Node-RED spricht auf
   Port 1880 nur HTTPS mit selbstsigniertem Zertifikat, und die Firewall des Servers lässt den Laptop dort nicht durch.
   Eine Freigabe ist nicht nötig. `install.ps1` verwendet diese Adresse als Standard.

Statt Zigbee geht auch eine Steckdose mit HTTP-API (Shelly, Tasmota): dafür die Knoten „MQTT-Nachricht“ und
„Befehl an Steckdose“ anpassen; die Nachricht trägt `msg.want = "on" | "off"`.

### 2. Laptop (als Administrator)
Am einfachsten in **Nbook HX Control**: Gruppe „Akku-Ladegrenze“ → Grenzen eintragen → „Einschalten“.
Der Token steht danach im Tab „Protokoll“. Oder direkt:
```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1                                   # 80/75 %, https://nr.home.rockel.cc/nbook-hx/charge
powershell -ExecutionPolicy Bypass -File .\install.ps1 -MaxPercent 85 -MinPercent 80     # andere Grenzen, Token bleibt
powershell -ExecutionPolicy Bypass -File .\install.ps1 -NodeRedUrl https://nr.home.rockel.cc/nbook-hx/charge   # Adresse ändern
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Token none                       # ohne Token
powershell -ExecutionPolicy Bypass -File .\install.ps1 -HomeNetwork 10.0.0.0/24          # anderes Heimnetz ('none' = immer senden)
```
Erneutes Ausführen (in der App: „Übernehmen“) ändert die Grenzen, URL und Token bleiben erhalten.

Prüfen: `status.ps1` (Aufgabe, Agent, Node-RED, Akkustand, letzte Logzeilen); ohne Senden: `charge-limit.ps1 -Once -DryRun`.

### Entfernen (als Administrator)
```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1                 # meldet Node-RED vorher "Steckdose an"
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1 -RemoveConfig   # löscht zusätzlich config.json mit dem Token
```
`uninstall.ps1` lässt `config.json` stehen. Der Token muss zu `TOKEN` in Node-RED passen, und ein neues `install.ps1`
würde sonst einen anderen erzeugen (dann antwortet Node-RED mit 403). So bleibt der Token auch beim Aus- und
Wiedereinschalten in Nbook HX Control erhalten. Nach `-RemoveConfig` zeigt `install.ps1` einen neuen Token an, der in
Node-RED eingetragen werden muss, oder man gibt ihn mit `-Token` vor.
Den Tab in Node-RED danach von Hand löschen.

## Zusammenspiel mit den anderen Fixes
- **Bildwiederholrate:** Während einer Ladepause läuft der Laptop technisch auf Akku. Damit das Display nicht bei jedem
  Zyklus zwischen 165 und 60 Hz wechselt (und kurz schwarz wird), zählt eine Ladepause dort als Netz.
  `refresh-rate-power.ps1` liest dafür `state.json` (nur wenn jünger als 2 min). Ändert sich die Pause ohne Wechsel der
  Stromquelle, startet der Agent die Prüfung der Bildwiederholrate selbst. Damit die installierte Kopie das kann, die
  Bildwiederholrate in Nbook HX Control einmal mit „Übernehmen“ neu installieren.
- **Energieeinstellungen:** In einer Ladepause gelten die Akku-Werte des Energieplans, also auch „Ruhezustand nach 30 min“
  bei Leerlauf. Das ist unkritisch: Im Ruhezustand verbraucht der Laptop praktisch nichts, nach dem Aufwachen übernimmt der Agent wieder.
- **Energiesparmodus:** Stand er auf „immer auf Akku“ (Akkuwert 100 %), dimmte Windows das Display in jeder Ladepause von
  100 auf 70 % und drosselte. Die Maßnahme `EnergySaver` in [../nbook-hx-power-settings](../nbook-hx-power-settings/) setzt
  die Schwelle auf 73 %, knapp unter die untere Ladegrenze. Wer die Grenzen ändert, zieht die Schwelle mit.

## Test (10.12.2026)
Diese Tests liefen noch mit einer Eve Energy (Bluetooth), die Node-RED über einen HomeKit-Schalter in Homebridge und
Automationen in Apple Home schaltete. Zum Umbau auf die Zigbee-Steckdose siehe „Test mit der Zigbee-Steckdose“ weiter unten.
Gerät am Schreibtisch, Grenzen 80/75 %.

| Test | Ergebnis |
|---|---|
| 1 Verbindung | `Node-RED erreichbar (https://nr.home.rockel.cc/…), Steckdose laut Node-RED: off`; Port 443 erreichbar, Host löst im LAN auf 192.168.66.93 auf |
| 2 Pause beginnt | 09:25:19 bei 80 % `on -> off`, 09:25:23 Akkubetrieb (Kernel-Power 105): Eve nach **4 s** aus |
| 3 Display in der Pause | `Netz (Ladepause) … Ist 165 Hz, Soll 165 Hz -> ok`, kein Wechsel auf 60 Hz |
| 4 Pause endet | 09:33:05 bei 75 % `off -> on`, 09:33:09 Netz; Bildwiederholrate dreimal `ok`, keine Umschaltung (Agent 1.1) |
| 5 Handbedienung, falscher Token | serverseitig geprüft (Plan 1): Rückstellung nach 3 s, falscher Token → 403 |
| 6 Watchdog | Laptop 10:08 aus, Eve ca. 10:16–10:17 aus (10 min nach dem letzten Heartbeat), Start 10:17:14 auf Akku |
| 7 Neustart | Agent 10:18:02 aktiv (48 s nach dem Start, vor der Anmeldung), `? -> on`, 10:18:07 Netz |
| Unterwegs, Backoff, Grenze anheben | Simulation mit vorgespieltem Akku und lokalem Endpunkt: keine Anfragen außerhalb des Heimnetzes, Wiederholung nach Backoff, angehobene Grenze beendet die Pause sofort |

### Warum keine Eve Energy mehr
Die Eve folgte nicht zuverlässig: am 10.12.2026 erst nach 13 bzw. 10 min (normal 3–5 s), einmal 34 min lang gar nicht
(Akku bis 95 %), bis sie von Hand geschaltet wurde. Eine Rückkontrolle in Node-RED, die den HomeKit-Schalter erneut
umschaltete, half dagegen nicht sicher. Vermutlich lag es an der Bluetooth-Strecke (nicht belegt). Rückkontrolle und
HomeKit-Weg sind mit der Zigbee-Steckdose entfallen.

Gefunden und behoben:
- **Doppelte Umschaltung beim Ladestart** (Agent 1.0): Das Ende der Pause wurde gemeldet, bevor der Strom zurück war;
  das Display ging kurz auf 60 Hz. Ab 1.1 gilt die Pause bis zum Netzstrom.
- **Agent beendete sich beim Schreiben von `state.json`** (Agent 1.2, 10.12.2026 20:27): Hält ein Leser die Datei gerade
  offen, scheitert das Ersetzen („Eine Datei kann nicht erstellt werden …“), und der Agent endete. Die Aufgabe startete ihn
  nicht neu; er musste von Hand gestartet werden. Ab 1.3 versucht er es fünfmal und läuft sonst weiter.
- **Helligkeit in der Pause** 100 → 70 %: Energiesparmodus „immer“, siehe oben.
- **Ruhezustand als Test 6 ungeeignet:** Der Laptop wachte nach etwa 70 s wieder auf (Quelle „USB Root Hub“, auch schon am
  09.12. vor der Ladegrenze). Das ist unabhängig von diesem Fix. Mit abgeschalteten Weckquellen (`UsbWake`) blieb er später in einem Test 55 min
  im Ruhezustand, siehe [USB-Aufwachen](../nbook-hx-stability/analysis/USB-Aufwachen.md).

Beobachtet: Unter Last dauerte Laden 75 → 80 % etwa 5 min, die Pause 80 → 75 % etwa 8 min, also ein Schaltvorgang alle
6–7 min. Mit 80/70 halbiert sich das ungefähr.

## Test mit der Zigbee-Steckdose (Stand 15.12.2026)
Zigbee-Steckdose über Zigbee2MQTT und der Flow aus diesem Ordner, Grenzen 80/75 %, Agent 1.3.

| Test | Ergebnis |
|---|---|
| Schalten an beiden Schwellen | am Gerät mehrfach geprüft: Die Steckdose schaltet bei 80 % aus (Ladepause) und bei 75 % wieder an |
| Verbindung zu Node-RED | `Node-RED erreichbar`, Steckdose laut Node-RED im Soll |

Nicht erfasst: Zeitangaben und die Reaktionszeit der Steckdose. Das Log mit den Schaltvorgängen ging beim Aus- und
Wiedereinschalten verloren (siehe unten). Ebenso wurden Watchdog, Start nach Neustart und Handbedienung (Tests 5–7 oben,
dort mit der Eve) mit der Zigbee-Steckdose nicht dokumentiert.

Gefunden und behoben:
- **403 von Node-RED nach „Ausschalten“ und „Einschalten“ in Nbook HX Control:** `uninstall.ps1` löschte den ganzen Ordner
  samt `config.json` und damit den Token. `install.ps1` erzeugte danach einen neuen, der nicht zu `TOKEN` in Node-RED
  passte. Jetzt bleibt `config.json` stehen (`-RemoveConfig` löscht sie mit). Das Log und die übrigen Dateien werden beim
  Entfernen weiterhin gelöscht.

## Risiken und Grenzen
- Steckt man den Laptop während einer Ladepause von Hand ab, hält er das bis zur unteren Grenze für eine Pause
  (Display bleibt bei 165 Hz). Danach fordert er „an“ und behandelt es als normalen Akkubetrieb.
- Ohne Node-RED oder Steckdose (Ausfall, unterwegs, Heimnetz anders adressiert) lädt der Laptop wie bisher bis 100 %. Es geht nie Strom verloren,
  außer der Watchdog hat die Steckdose bei ausgeschaltetem Laptop abgeschaltet und der Agent startet nicht. Dann lädt
  der Laptop nicht, bis man die Steckdose von Hand einschaltet.
- Der Endpunkt in Node-RED ist nur durch den Token geschützt und für das LAN gedacht, nicht für das Internet.
- Windows meldet den Akkustand in ganzen Prozent und erst nach einer Weile genau; die Grenzen sind auf ±1–2 % genau.
