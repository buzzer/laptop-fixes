# Plan 1: Node-RED und Homebridge für die Akku-Ladegrenze

> **Überholt:** Seit 10.12.2026 schaltet Node-RED eine Zigbee-Steckdose direkt, siehe [README](README.md).

**Ausführung:** Claude Code unter WSL, Modell Sonnet 5.5
**Repo:** `/mnt/c/Tools/laptop-fixes`, Branch `feature/charge-limit` (schon auf GitHub)
**Gegenstück:** [PLAN-2-laptop.md](PLAN-2-laptop.md) (Windows-Seite, Claude Code Desktop)

## Ziel
Der Laptop-Agent meldet den Akkustand per HTTP an Node-RED (gibt es schon). Node-RED schaltet die Steckdose aber
nicht mehr per HTTP, sondern setzt per MQTT einen virtuellen HomeKit-Schalter „Nbook laden“ in Homebridge
(`mqttthing`). Zwei Automationen in Apple Home, die das Apple TV ausführt, schalten damit die Eve Energy.

```
Laptop-Agent --HTTP POST /nbook-hx/charge--> Node-RED --MQTT (retained)--> Homebridge/mqttthing "Nbook laden"
                                                ^                                    |
                                                +-------- MQTT setOn (Handbedienung) +--> Apple Home (Apple TV) --> Eve Energy
```

## Ausgangslage (Stand 10.12.2026)
| Was | Wo |
|---|---|
| Node-RED und MQTT-Broker (Mosquitto o. ä.) | `192.168.66.99`. In Node-RED gibt es schon eine Broker-Verbindung (Config-Knoten `mqtt-broker`), die wiederverwendet wird. |
| Homebridge mit dem Plugin `homebridge-mqttthing` (schon im Einsatz) | Raspberry Pi `192.168.66.93` |
| Apple TV als HomeKit-Steuerzentrale, Eve Energy (ältere HomeKit-Version) in Apple Home | LAN |
| Flow-Vorlage (noch für HTTP-Steckdosen) | `nbook-hx-charge-limit/node-red-flow.json` |
| Agent, Doku | `nbook-hx-charge-limit/charge-limit.ps1`, `README.md` (Abschnitt „Node-RED“) |

**Bekanntes Problem:** Vom Laptop aus ist `192.168.66.99:1880` nicht erreichbar (TCP-Verbindungsaufbau läuft in einen
Timeout, nicht „abgelehnt“). Port 22 ist offen. Ein Timeout deutet auf eine Firewall oder eine Bindung nur an
localhost bzw. ein Docker-Netz hin.

**Festgelegte Entscheidungen**
- **Node-RED regelt allein.** Schaltet jemand „Nbook laden“ von Hand in der Home-App, stellt Node-RED den Schalter auf
  das Soll des Agenten zurück.
- **Topics:**
  - `nbook-hx/charge/plug`: Soll von Node-RED, `on`/`off`, retained, QoS 1. Das ist das `getOn` von mqttthing.
  - `nbook-hx/charge/plug/set`: Handbedienung aus HomeKit. Das ist das `setOn` von mqttthing.
- **Unverändert bleiben:** der HTTP-Endpunkt `POST /nbook-hx/charge` mit Token-Prüfung (Header `X-Nbook-Token`), die
  Antwort `{ok, plug}`, der Watchdog (`WATCHDOG_MIN` = 10, `WATCHDOG_ACTION` = `off`) und das erneute Senden alle 5 min.
  Der Agent auf dem Laptop wird nicht geändert.

## Regeln für die Ausführung
- **Erst fragen:** Firewall-Regeln, Dienste neu starten, Homebridge-Konfiguration ändern und Node-RED deployen erst
  nach Rückfrage beim Benutzer. Vorher kurz zeigen, was geändert wird.
- **Vorher sichern:** Vor jeder Änderung Sicherungen anlegen: Homebridge `config.json` und die Node-RED-Flows
  (`GET /flows` bzw. `flows.json`).
- **Nichts anderes anfassen:** Bestehende Flows, Accessories und die Broker-Verbindung nicht ändern. Nur den Tab
  „Nbook HX Ladegrenze“ und das neue Accessory anlegen bzw. ändern.
- **Keine Geheimnisse ins Repo:** Passwörter des Brokers und der Token gehören nicht ins Repo. In der Repo-Vorlage
  bleiben Platzhalter.
- **Git aus WSL:** Auf `/mnt/c` vorher `git config core.fileMode false` im Repo prüfen, sonst erscheinen alle Dateien als
  geändert. Zeilenenden regelt `.gitattributes` (`*.ps1` CRLF, `*.md` LF).
- **Nur eigene Dateien:** Nur `node-red-flow.json` und die Abschnitte „Node-RED“ und „Einrichtung → 1.“ in `README.md`
  ändern. Den Rest übernimmt Plan 2.

## Schritte

### 1. Zugang und Bestandsaufnahme (nur lesen)
1. **SSH prüfen:** Zugang zu `192.168.66.99` und `192.168.66.93` testen. Fehlt der Schlüssel, den Benutzer fragen und
   nichts raten.
2. **Node-RED auf .99:**
   - Wie läuft es? Mit `systemctl status nodered` oder `docker ps`.
   - Wo lauscht es? `ss -tlnp | grep 1880`.
   - Wie ist die Firewall eingestellt? `sudo ufw status` bzw. `sudo nft list ruleset` / `iptables -S`.
   - `settings.js`: `uiPort`, `uiHost`, `adminAuth`, `httpNodeRoot`, `httpNodeAuth`.
3. **Broker auf .99:** Den Broker-Config-Knoten in den Flows finden: `type: "mqtt-broker"`, ID, Host, Port, Benutzer.
   Mit `mosquitto_sub -h 192.168.66.99 -t 'nbook-hx/#' -v` prüfen, ob man mitlesen kann.
4. **Homebridge auf .93:**
   - Wie läuft es? Meist als `hb-service`, die Konfiguration liegt dann unter `/var/lib/homebridge/config.json`.
   - Vorhandene `mqttthing`-Accessories ansehen: Broker-URL, Anmeldung, Schema der Topics.
   - Version von `homebridge-mqttthing` notieren.
5. **Ergebnis zusammenfassen** und dem Benutzer vorlegen: Ursache der Port-Sperre, Broker-ID, Ort der Homebridge-Konfiguration.

### 2. Node-RED vom LAN erreichbar machen (Port 1880)
1. **Freigabe vorschlagen:** Port 1880 nur für das LAN `192.168.66.0/24` öffnen, nicht nach außen. Bei Docker das
   Port-Mapping prüfen. Bei `uiHost: "127.0.0.1"` diese Einstellung oder einen Reverse-Proxy klären. **Erst nach Zustimmung**
   ändern.
2. **Admin-Oberfläche prüfen:** Ist sie ohne `adminAuth` offen, den Benutzer darauf hinweisen. Ändern nur auf
   ausdrücklichen Wunsch, das ist nicht Teil dieser Aufgabe.
3. **Erreichbarkeit testen:** Aus WSL mit `nc -zv 192.168.66.99 1880`. Den Test vom Laptop selbst übernimmt Plan 2.

### 3. Homebridge: Accessory „Nbook laden“ (mqttthing)
1. **Sichern:** `config.json` sichern.
2. **Accessory ergänzen.** Broker-URL und Anmeldung wie bei den vorhandenen mqttthing-Accessories:
   ```json
   {
     "accessory": "mqttthing",
     "type": "switch",
     "name": "Nbook laden",
     "url": "mqtt://192.168.66.99:1883",
     "username": "<wie vorhandene>",
     "password": "<wie vorhandene>",
     "topics": {
       "getOn": "nbook-hx/charge/plug",
       "setOn": "nbook-hx/charge/plug/set"
     },
     "onValue": "on",
     "offValue": "off",
     "logMqtt": true
   }
   ```
   `logMqtt` nach den Tests wieder entfernen.
3. **Prüfen und neu starten:** JSON mit `jq . config.json` prüfen. Homebridge erst **nach Rückfrage** neu starten
   (`sudo hb-service restart` oder über die Oberfläche).
4. **Benutzer:** prüft, dass „Nbook laden“ in der Home-App erscheint, und legt zwei Automationen an (Klickanleitung
   kommt in die README, siehe Schritt 6):
   - „Wenn ‚Nbook laden' eingeschaltet wird → Eve Energy einschalten“
   - „Wenn ‚Nbook laden' ausgeschaltet wird → Eve Energy ausschalten“

### 4. Flow umbauen (`nbook-hx-charge-limit/node-red-flow.json`)
1. **Ersetzen:** Die Knoten „URL der Steckdose“, „Steckdose schalten“ (http request), „Ergebnis“, „Fehler“ (catch) und
   „Steckdose nicht erreichbar“ werden ersetzt durch:
   - **Funktion „MQTT-Nachricht“:** `msg.topic = env.get('PLUG_TOPIC')`, `msg.payload = msg.want`,
     `msg.retain = true`, `msg.qos = 1`. Danach `flow.set('plug', msg.want)`, `flow.set('lastSwitch', Date.now())` und
     den Status setzen.
   - **`mqtt out`-Knoten** mit Verweis auf den **vorhandenen** Broker-Config-Knoten. In der Repo-Vorlage steht dafür der
     Platzhalter `"broker": "BROKER_ID"`; beim Deploy wird die echte ID eingesetzt (Schritt 5). Ohne passende ID legt
     Node-RED beim Import einen unbekannten Config-Knoten an, das vermeiden.
2. **Handbedienung:** Ein `mqtt in` auf `PLUG_SET_TOPIC` führt in die Funktion „Handbedienung“:
   - Den Wert normalisieren: mqttthing schickt `on`/`off` wegen `onValue`/`offValue`. Zur Sicherheit auch `true`/`false`
     und `1`/`0` annehmen.
   - Das Soll ist das letzte `want` des Agenten. Dafür in „Prüfen und merken“ zusätzlich `flow.set('want', p.want)`.
     Nach einem Watchdog gilt dessen Aktion.
   - Weicht die Handbedienung vom Soll ab: nach 3 s das Soll erneut senden (`retain`). Im Status
     „Handbedienung zurückgestellt“ anzeigen und mit `node.warn` protokollieren.
   - Stimmt sie mit dem Soll überein: nichts tun. Das verhindert eine Endlosschleife, falls mqttthing beim Setzen über
     `getOn` ein Echo auf `setOn` schickt (in Schritt 5 prüfen).
   - Ist noch kein Soll bekannt (z. B. nach einem Neustart von Node-RED): nichts tun.
3. **Umgebungsvariablen des Tabs:**
   - Entfernen: `PLUG_ON_URL`, `PLUG_OFF_URL`.
   - Neu: `PLUG_TOPIC` = `nbook-hx/charge/plug`, `PLUG_SET_TOPIC` = `nbook-hx/charge/plug/set`.
   - Unverändert: `TOKEN`, `WATCHDOG_MIN`, `WATCHDOG_ACTION`.
   - Tab-Info und den Kommentar-Knoten anpassen.
4. **Unverändert lassen:** Token-Prüfung, das Senden bei Änderung bzw. alle 5 min, die Antwort an den Agenten und den Watchdog.
   Die Knoten-IDs behalten das Schema `4e62b0c1d7a90aXX`; neue Knoten fortlaufend nummerieren.
5. **JSON prüfen:** mit `jq . node-red-flow.json`. Alle `wires` müssen auf vorhandene IDs zeigen. Dafür ein kleines
   `jq`-Skript oder Python nutzen.

### 5. Deploy und Test auf dem Server
1. **Token:** Den Token vom Benutzer erfragen. Er entsteht bei der Installation auf dem Laptop (Plan 2, Phase A) und
   steht in Nbook HX Control im Tab „Protokoll“. Ist Phase A noch nicht erledigt, mit leerem `TOKEN` nur testen
   (nicht produktiv lassen) und den Benutzer darauf hinweisen.
2. **Sichern und vorbereiten:** `GET /flows` sichern. Eine Kopie der Vorlage bauen, in der `BROKER_ID` durch die echte
   ID und `TOKEN` durch den Wert ersetzt sind. Diese Kopie nur in `/tmp` ablegen, nie im Repo.
3. **Deployen**, **nach Rückfrage**, über die Admin-API auf dem Server (bei `adminAuth` mit Bearer-Token):
   - Tab neu: `POST /flow` mit `{label, nodes, configs: [], env, info}`.
   - Tab schon vorhanden: `PUT /flow/<tab-id>`.

   So bleiben andere Flows unangetastet. Danach prüfen, dass `GET /flows` den Tab genau einmal enthält.
4. **Tests.** In einem zweiten Terminal mitlesen: `mosquitto_sub -h 192.168.66.99 -t 'nbook-hx/#' -v`.
   1. **Abschalten:**
      `curl -s -X POST http://localhost:1880/nbook-hx/charge -H 'Content-Type: application/json' -H 'X-Nbook-Token: <token>' -d '{"percent":85,"ac":true,"want":"off","max":80,"min":75,"host":"test"}'`
      → Antwort `{"ok":true,"plug":"off"}`, retained `off` auf `nbook-hx/charge/plug`. Der Benutzer bestätigt:
      „Nbook laden“ ist aus und die Eve schaltet ab.
   2. **Einschalten:** wie 1 mit `"want":"on"` → `on`, die Eve schaltet ein.
   3. **Falscher Token:** → HTTP 403, keine MQTT-Nachricht.
   4. **Handbedienung:** Der Benutzer schaltet „Nbook laden“ in der Home-App um → auf `.../set` erscheint der Wert,
      nach ca. 3 s wird das Soll erneut gesendet, und die Eve geht wieder in den Sollzustand.
   5. **Echo prüfen:** Nach Test 1 und 2 darauf achten, ob auf `.../set` ein Echo kommt und es keine Schleife gibt.
   6. **Watchdog:** `WATCHDOG_MIN` vorübergehend auf `1` setzen, einmal `on` senden, dann 2 min nichts → `off`.
      Danach wieder `10`. Alternativ das Verhalten nur am Status-Text belegen, wenn der Benutzer kein Umschalten möchte.
   7. **Neustart von Homebridge:** Der Schalter steht danach wieder auf dem retained Soll.
5. **Aufräumen:** `logMqtt` in Homebridge entfernen (Rückfrage vor dem Neustart) und den Testzustand zurücksetzen.
   Am Ende `want: "on"` senden, damit der Laptop nicht ohne Strom bleibt, bis der echte Agent übernimmt.

### 6. Doku und Commit
1. **`README.md` anpassen:** Abschnitt „Node-RED“ und „Einrichtung → 1. Node-RED“ auf den Weg über MQTT und HomeKit
   umschreiben:
   - Ablaufbild, Topics, das mqttthing-Accessory (ohne Passwort), die Klickanleitung für die zwei Automationen in der
     Home-App, die Rückstellung der Handbedienung, die Bedeutung von retained.
   - Den Weg über HTTP-Steckdosen (Shelly/Tasmota) als Alternative in einem Satz erwähnen: Knoten „MQTT-Nachricht“ und
     `mqtt out` durch einen HTTP-Aufruf ersetzen.
2. **Port-Freigabe dokumentieren**, falls eine eingerichtet wurde: was geändert wurde und wie man es zurücknimmt.
3. **Commit auf `feature/charge-limit`** mit englischer Nachricht im Stil des Repos, z. B.
   `Switch the charge plug via MQTT and a HomeKit switch`, plus Co-Authored-By-Zeile. Nur nach Rückfrage pushen.
4. **Abschlussbericht an den Benutzer:**
   - Was auf .99 und .93 geändert wurde und wo die Sicherungen liegen.
   - Die Testergebnisse.
   - Was noch offen ist, vor allem Plan 2, Phase B.

## Fertig, wenn
- Port 1880 ist aus dem LAN erreichbar (oder der Benutzer hat bewusst etwas anderes entschieden).
- „Nbook laden“ ist in der Home-App vorhanden, beide Automationen schalten die Eve.
- Der Flow ist deployt. Die Tests 1–7 sind bestanden oder ihre Abweichungen begründet.
- `node-red-flow.json` und `README.md` sind auf dem Branch committet. Es sind keine Geheimnisse im Repo.
