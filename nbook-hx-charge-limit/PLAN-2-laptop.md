# Plan 2: Laptop-Seite der Akku-Ladegrenze (Installation, Test, Doku)

**Ausführung:** Claude Code Desktop unter Windows, Modell Sonnet 5.5
**Repo:** `C:\Tools\laptop-fixes`, Branch `feature/charge-limit` (schon auf GitHub)
**Gegenstück:** [PLAN-1-node-red-homebridge.md](PLAN-1-node-red-homebridge.md) (Node-RED und Homebridge, Claude Code unter WSL)

## Ziel
Die Ladegrenze läuft produktiv auf dem Nbook HX: Der Agent hält den Akku zwischen 75 und 80 %, das Display bleibt
während einer Ladepause bei 165 Hz, und die Tests sind wie bei den anderen Fixes in der README dokumentiert.

## Ausgangslage (Stand 10.12.2026)
- **Code ist fertig** und auf dem Branch committet: `nbook-hx-charge-limit/` mit `charge-limit.ps1`, `install.ps1`,
  `status.ps1`, `uninstall.ps1`, `node-red-flow.json` und `README.md`.
- **Nbook HX Control** hat die Gruppe „Akku-Ladegrenze“ mit den Feldern „aus bei %“ (80) und „an bei %“ (75).
- **Bildwiederholrate:** `refresh-rate-power.ps1` behandelt eine Ladepause als Netz. Dafür liest es
  `C:\ProgramData\NbookHxChargeLimit\state.json`, wenn die Datei jünger als 2 min ist.
- **Lokal getestet:** die Entscheidungslogik (9 Fälle), der Agent gegen einen nachgebauten Endpunkt, `status.ps1`, der
  App-Selbsttest (`-NoShow`) und die Pausenprüfung der Bildwiederholrate.
- **Noch nicht getestet:** die echte Installation als Administrator und der Weg bis zur Steckdose.
- **Geändert gegenüber dem ersten Entwurf:** Node-RED schaltet die Steckdose jetzt per MQTT. Ein mqttthing-Schalter in
  Homebridge löst Automationen in Apple Home aus (Apple TV), die die Eve Energy schalten. Das erledigt Plan 1.
  **Am Agenten ändert sich dadurch nichts:** Er meldet weiter per HTTP an `http://192.168.66.99:1880/nbook-hx/charge`.
- **Bekanntes Problem:** Port 1880 auf `192.168.66.99` ist vom Laptop aus nicht erreichbar. Plan 1, Schritt 2 behebt das.

## Reihenfolge der beiden Pläne
1. **Plan 2, Phase A** (hier): installieren, Token erzeugen. Dauert ca. 5 min und braucht den Benutzer für die UAC-Abfrage.
2. **Plan 1** (WSL): Node-RED und Homebridge umbauen. Der Benutzer gibt dort den Token aus Phase A ein.
3. **Plan 2, Phase B** (hier): Ende-zu-Ende-Tests auf dem Laptop, Doku, Commit.

## Regeln für die Ausführung
- **Administratorrechte:** Alles, was Administratorrechte braucht, macht der Benutzer selbst: Klick in Nbook HX Control
  und UAC-Abfrage bestätigen. Claude startet keine erhöhten Prozesse und umgeht die UAC nicht.
- **Token:** Den Token nicht ins Repo und nicht in Commit-Nachrichten schreiben.
- **Arbeitsteilung bei Dateien:** Nicht ändern: `node-red-flow.json` und die README-Abschnitte „Node-RED“ und
  „Einrichtung → 1.“. Die gehören Plan 1. Vor dem Bearbeiten der README `git pull`, falls Plan 1 schon gepusht hat. Läuft
  Plan 1 gleichzeitig in derselben Arbeitskopie, nur nacheinander committen und vorher `git status` prüfen.
- **Dateiformate:** `.ps1` als UTF-8 mit BOM und CRLF speichern, `.md` als LF (siehe `.gitattributes`).
- **Grenzen zurücksetzen:** Während der Tests geänderte Grenzen am Ende wieder auf 80/75 setzen.

## Phase A: Installation (vor Plan 1)
1. **Branch prüfen:** `git -C C:\Tools\laptop-fixes status -sb` muss `feature/charge-limit` ohne offene Änderungen zeigen.
2. **Ladegrenze einschalten:** Den Benutzer bitten, in Nbook HX Control unter „Akku-Ladegrenze“ mit 80/75 auf
   **„Einschalten“** zu klicken.
   - Ist die App schon offen, vorher „Aktualisieren“ oder die App neu starten, damit die neue Gruppe erscheint.
   - Der Tab „Protokoll“ zeigt danach den **neuen Token**. Den Benutzer bitten, ihn für Plan 1 bereitzuhalten.
     Claude selbst kann `config.json` nicht lesen, sie ist nur für Administratoren lesbar.
3. **Bildwiederholrate neu installieren:** Den Benutzer bitten, unter „Bildwiederholrate“ auf **„Übernehmen“** zu klicken.
   Erst dann enthält die installierte Kopie unter `C:\ProgramData\NbookHxRefreshRate` die Pausenprüfung. Prüfen:
   `Select-String -Path C:\ProgramData\NbookHxRefreshRate\refresh-rate-power.ps1 -Pattern Test-ChargePause` findet einen Treffer.
4. **Prüfen ohne Administratorrechte:**
   - `Get-Content C:\ProgramData\NbookHxChargeLimit\state.json`: `Time` ist aktuell und läuft weiter.
   - `Get-Content C:\ProgramData\NbookHxChargeLimit\charge-limit.log -Tail 10`: Der Agent ist gestartet. Solange
     Port 1880 gesperrt ist, steht dort einmal „Node-RED nicht erreichbar“. Das ist erwartet.
   - `Get-ScheduledTask -TaskPath '\NbookHxChargeLimit\'`: Die Aufgabe läuft.
5. **Dem Benutzer melden:** Phase A ist fertig, jetzt Plan 1 starten.

## Phase B: Ende-zu-Ende-Tests (nach Plan 1)
Zuerst die Verbindung prüfen: `Test-NetConnection 192.168.66.99 -Port 1880` muss `TcpTestSucceeded = True` ergeben.
Danach die Tests in dieser Reihenfolge. Für jeden Test Uhrzeit, Logzeilen und Beobachtung notieren.

| # | Test | Erwartung |
|---|---|---|
| 1 | Agent meldet sich | Das Log zeigt „Node-RED erreichbar … Steckdose laut Node-RED: …“. `status.ps1` (in der App: Gruppe „Akku-Ladegrenze“) zeigt den Punkt grün. |
| 2 | Ladepause beginnt | Bei einem Akkustand ≥ 80 % schaltet die Eve innerhalb von ca. 30 s ab. Die Stromquelle wechselt auf Akku (Log, `state.json` mit `Pause: true`). |
| 3 | Display in der Pause | Das Log der Bildwiederholrate (`%LOCALAPPDATA%\NbookHxRefreshRate\refresh-rate.log`) zeigt `Netz (Ladepause) … Soll 165 Hz`. Kein Wechsel auf 60 Hz, kein Schwarzbild. |
| 4 | Ladepause endet | Bei ≤ 75 % schaltet die Eve wieder ein und der Laptop lädt. Zum schnelleren Test die Grenzen vorübergehend in der App auf z. B. „aus bei“ = aktueller Stand − 1 und „an bei“ = aktueller Stand − 2 setzen und „Übernehmen“ klicken (der Benutzer klickt). Danach wieder 80/75. |
| 5 | Handbedienung | Der Benutzer schaltet „Nbook laden“ in der Home-App um. Node-RED stellt es nach wenigen Sekunden zurück, der Agent bleibt unberührt. |
| 6 | Ruhezustand länger als 10 min | Der Watchdog schaltet die Eve aus. Nach dem Aufwachen meldet sich der Agent innerhalb von 20 s und schaltet bei Bedarf wieder ein. Ein Wechsel auf das Akku-Profil ist erwartet. |
| 7 | Neustart | Die Aufgabe startet ca. 30 s nach dem Hochfahren, vor der Anmeldung. Im Log steht ein neuer „Agent gestartet“ mit neuer PID. |
| 8 | Unterwegs (optional) | WLAN aus: Im Log steht einmal „Node-RED nicht erreichbar“, der Laptop lädt normal. Mit WLAN: Im Log steht wieder „erreichbar“. |
| 9 | Grenze 100 (optional) | Mit „aus bei“ = 100 bleibt die Eve an. Danach wieder 80/75. |

**Bei Fehlern:** Erst `status.ps1` und die Logs lesen, dann gezielt beheben. Läge die Ursache in Node-RED oder
Homebridge, dem Benutzer die Beobachtung für die WSL-Session formulieren, nicht selbst auf den Servern ändern.
Korrekturen am Agenten in `nbook-hx-charge-limit\` vornehmen, mit dem Parser prüfen
(`[System.Management.Automation.Language.Parser]::ParseFile`) und den Benutzer per „Übernehmen“ neu installieren lassen.

## Phase C: Doku und Commit
1. **`nbook-hx-charge-limit/README.md`:**
   - Neuer Abschnitt **„Test (<Datum>)“** im Stil von `nbook-hx-refresh-rate-power/README.md`: eine Tabelle Test →
     Ergebnis mit kurzen Zitaten aus den Logs, dazu Auffälligkeiten.
   - Die Abschnitte „Zusammenspiel mit den anderen Fixes“ und „Risiken und Grenzen“ an die Beobachtungen anpassen,
     z. B. die tatsächliche Verzögerung der Apple-Home-Automation.
   - „Einrichtung → 2. Laptop“ prüfen: Der Hinweis auf den Token muss zum Weg aus Plan 1 passen.
2. **Root-`README.md`:** Die Zeile zu `nbook-hx-charge-limit` erwähnt „Eve über HomeKit (Homebridge/mqttthing)“ statt nur
   einer allgemeinen Steckdose.
3. **Diese beiden Plan-Dateien** stehen lassen, so wie `PLAN.md` in `nbook-hx-control`.
4. **Commit auf `feature/charge-limit`:** englische Nachricht im Stil des Repos, z. B. `Record charge limit tests`, mit
   Co-Authored-By-Zeile. Pushen und einen Pull Request nach `main` öffnen **nur nach Rückfrage**.
5. **Abschlussbericht an den Benutzer:** Testergebnisse, offene Punkte, was nicht geprüft werden konnte.

## Fertig, wenn
- Die Aufgabe `\NbookHxChargeLimit\Agent` läuft, `status.ps1` zeigt die Ladegrenze aktiv (grün), und die Grenzen stehen auf 80/75.
- Die Tests 1–7 sind bestanden oder ihre Abweichungen dokumentiert und begründet.
- Die README enthält die Testergebnisse. Alles ist auf dem Branch committet, ohne Token.
