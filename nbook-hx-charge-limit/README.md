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
charge-limit.ps1 (SYSTEM)  --HTTPS POST /nbook-hx/charge {percent, ac, want, ...}-->  Node-RED  --MQTT/HomeKit-->  Eve Energy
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
  Bildwiederholrate für die paar Sekunden, die die Eve braucht, kurz 60 Hz.

### Node-RED ([`node-red-flow.json`](node-red-flow.json))
Node-RED schaltet die Steckdose (Eve Energy) nicht selbst, sondern über einen virtuellen HomeKit-Schalter:

```
Laptop-Agent --HTTPS POST /nbook-hx/charge--> Node-RED --MQTT (retained)--> Homebridge/mqttthing "Nbook laden"
                                                  ^                                    |
                                                  +----- MQTT set (Handbedienung) -----+--> Apple Home (Apple TV) --> Eve Energy
```

| Topic | Richtung | Inhalt |
|---|---|---|
| `nbook-hx/charge/plug` | Node-RED → Homebridge | Soll `on`/`off`, retained, QoS 1 (`getOn`) |
| `nbook-hx/charge/plug/set` | Homebridge → Node-RED | Handbedienung in der Home-App (`setOn`) |

Ein eigener Tab „Nbook HX Ladegrenze“:
- `POST /nbook-hx/charge`: prüft den Token (Header `X-Nbook-Token`), sendet das Soll bei einer Änderung und zusätzlich
  alle 5 min. Antwort `{ok, plug}`.
- **Retained:** Der Broker merkt sich das letzte Soll. Nach einem Neustart von Homebridge steht der Schalter sofort wieder richtig.
- **Handbedienung:** Node-RED regelt allein. Schaltet jemand „Nbook laden“ von Hand um, sendet Node-RED nach 3 s wieder das Soll.
  Nach einem Neustart von Node-RED greift das erst, wenn der Agent oder der Watchdog ein Soll gesetzt hat.
  Wer die Eve selbst umschaltet, ändert den Schalter nicht; das merkt Node-RED erst an `ac` (Rückkontrolle).
- **Rückkontrolle** („Nachschalten“): Jede Meldung enthält `want` und `ac`. Passt `ac` beim selben Soll mindestens 45 s
  nicht dazu, sendet Node-RED das Gegenteil des Solls und 5 s später das Soll (beides retained, QoS 1). Der Schalter
  ändert sich dadurch wirklich, und die Automation läuft erneut. Höchstens ein Versuch alle 50 s, nach 5 Versuchen alle
  5 min (z. B. von Hand abgesteckter Laptop). Das Gegenteil wird nicht als Soll gespeichert. Jeder Versuch und die
  Rückkehr stehen als Warnung im Debug-Fenster. Der Watchdog hat keine Rückkontrolle, weil ein stummer Laptop kein
  `ac` meldet.
  - **Anlass (10.12.2026):** Abschalten um 11:27:50 bei 80 %, die Eve folgte erst 11:40:28 (Akku bis 88 %). Einschalten
    um 12:50:06 bei 75 %, die Eve folgte erst 12:59:40 (Akku bis 64 %). Normal sind 3–5 s. Das erneute Senden alle
    5 min ändert den Wert des Schalters nicht und startet die Automation daher nicht. Ursache ist vermutlich die
    Bluetooth-Strecke zur Eve (nicht belegt).
- **Watchdog** (jede Minute): Kommt `WATCHDOG_MIN` Minuten (Standard 10) keine Meldung, ist der Laptop aus, im
  Ruhezustand oder unterwegs. Dann gilt `WATCHDOG_ACTION`:
  - `off` (Standard): kein Laden auf 100 % im ausgeschalteten Zustand. Beim nächsten Start schaltet der Agent die
    Steckdose wieder ein, wenn der Akku unter der unteren Grenze liegt.
  - `on`: der Laptop hat nie ohne Strom zu kämpfen, lädt aber ausgeschaltet bis 100 %.
  - `keep`: nichts tun.
- `uninstall.ps1` meldet ein letztes `on` mit `final: true`; danach bleibt der Watchdog still.

## Einrichtung

### 1. Node-RED, Homebridge und Apple Home
1. **Node-RED:** Menü → Import → `node-red-flow.json`. In einem der beiden MQTT-Knoten den vorhandenen Broker wählen (in der
   Vorlage steht der Platzhalter `BROKER_ID`), beim anderen denselben. Doppelklick auf den Tab → *Environment Variables* →
   `TOKEN` = der Token, den `install.ps1` ausgibt (leer = keine Prüfung). Deploy.
2. **Homebridge** (Plugin `homebridge-mqttthing`): Accessory ergänzen, Anmeldung am Broker wie bei den anderen, dann neu starten.
   ```json
   { "accessory": "mqttthing", "type": "switch", "name": "Nbook laden", "url": "mqtt://192.168.66.99:1883",
     "topics": { "getOn": "nbook-hx/charge/plug", "setOn": "nbook-hx/charge/plug/set" },
     "onValue": "on", "offValue": "off" }
   ```
3. **Home-App**, zwei Automationen (das Apple TV führt sie aus): Tab *Automation* → *+* → *Ein Gerät wird gesteuert* →
   „Nbook laden“ → *Wird eingeschaltet* → Eve Energy wählen → *Einschalten*. Die zweite genauso mit *Wird ausgeschaltet* →
   *Ausschalten*.
4. **Adresse für den Laptop:** `https://nr.home.rockel.cc/nbook-hx/charge` (HTTPS-Proxy Caddy vor Node-RED). Node-RED spricht auf
   Port 1880 nur HTTPS mit selbstsigniertem Zertifikat, und die Firewall des Servers lässt den Laptop dort nicht durch.
   Eine Freigabe ist nicht nötig. `install.ps1` verwendet diese Adresse als Standard.

Statt HomeKit geht auch eine Steckdose mit HTTP-API (Shelly, Tasmota): dafür die Knoten „MQTT-Nachricht“ und „Soll an HomeKit“
durch einen HTTP-Aufruf ersetzen; die Nachricht trägt `msg.want = "on" | "off"`.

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
- **Energiesparmodus:** Stand er auf „immer auf Akku“ (Akkuwert 100 %), dimmte Windows das Display in jeder Ladepause von
  100 auf 70 % und drosselte. Die Maßnahme `EnergySaver` in [../nbook-hx-power-settings](../nbook-hx-power-settings/) setzt
  die Schwelle auf 73 %, knapp unter die untere Ladegrenze. Wer die Grenzen ändert, zieht die Schwelle mit.

## Test (10.12.2026)
Gerät am Schreibtisch, Eve Energy über Homebridge/mqttthing und Apple TV, Grenzen 80/75 %.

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

### Rückkontrolle (10.12.2026, nachmittags)
| Test | Ergebnis |
|---|---|
| Logik offline | Tests im Repo `SmartHome` (`tests/charge-limit.test.js`): unter/über 45 s, Abstand der Versuche, Wechsel auf 5 min, Sollwechsel während des Impulses |
| Einschalten | Eve beim Laden von Hand aus (13:09:21): 1 Versuch, Netz nach 78 s zurück |
| Abschalten | Eve in der Pause über das Apple TV ein (13:58:07, Bluetooth am iPhone aus): 1 Versuch, nach 91 s wieder aus |
| Normalbetrieb | Einschalten bei 75 % (6 s) und Abschalten bei 80 % (3 s) ohne Impuls |

**Nicht geholfen** hat die Rückkontrolle bei einem echten Ausfall: Ab 13:21:09 folgte die Eve dem Abschalten nicht,
auch nicht nach 10 Versuchen (Akku bis 95 %). Erst das Schalten von Hand um 13:55 beendete ihn (die Eve reagierte
sofort). Die Ursache ist offen.

Das Abschalten lässt sich nur testen, solange der Akku noch bei mindestens der oberen Grenze steht: Darunter wertet der
Agent Netzstrom als Laden und wechselt selbst auf `on`.

Gefunden und behoben:
- **Doppelte Umschaltung beim Ladestart** (Agent 1.0): Das Ende der Pause wurde gemeldet, bevor der Strom zurück war;
  das Display ging kurz auf 60 Hz. Ab 1.1 gilt die Pause bis zum Netzstrom.
- **Helligkeit in der Pause** 100 → 70 %: Energiesparmodus „immer“, siehe oben.
- **Ruhezustand als Test 6 ungeeignet:** Der Laptop wachte nach etwa 70 s wieder auf (Quelle „USB Root Hub“, auch schon am
  09.12. vor der Ladegrenze). Das ist unabhängig von diesem Fix. Mit abgeschalteten Weckquellen (`UsbWake`) blieb er später in einem Test 55 min
  im Ruhezustand, siehe [USB-Aufwachen](../nbook-hx-stability/analysis/USB-Aufwachen.md).

Beobachtet: Unter Last dauerte Laden 75 → 80 % etwa 5 min, die Pause 80 → 75 % etwa 8 min, also ein Schaltvorgang alle
6–7 min. Mit 80/70 halbiert sich das ungefähr.

## Risiken und Grenzen
- Steckt man den Laptop während einer Ladepause von Hand ab, hält er das bis zur unteren Grenze für eine Pause
  (Display bleibt bei 165 Hz). Danach fordert er „an“ und behandelt es als normalen Akkubetrieb.
- Ohne Node-RED oder Steckdose (Ausfall, unterwegs, Heimnetz anders adressiert) lädt der Laptop wie bisher bis 100 %. Es geht nie Strom verloren,
  außer der Watchdog hat die Steckdose bei ausgeschaltetem Laptop abgeschaltet und der Agent startet nicht. Dann lädt
  der Laptop nicht, bis man die Steckdose von Hand einschaltet.
- Der Endpunkt in Node-RED ist nur durch den Token geschützt und für das LAN gedacht, nicht für das Internet.
- Windows meldet den Akkustand in ganzen Prozent und erst nach einer Weile genau; die Grenzen sind auf ±1–2 % genau.
