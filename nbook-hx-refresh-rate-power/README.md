# Nbook HX: Bildwiederholrate je nach Stromquelle (60 Hz Akku / 165 Hz Netz)

## Gerät
- Notebook „Nbook HX“, Platine **EM_APX938_V2.0**, BIOS **AMI ARB938_V00.26NE2**
- AMD Ryzen 9 6900HX / Radeon 680M (AMD-Treiber 32.0.21045.16010, AMD Software 26.10.1)
- Internes Panel 2560×1440, Modi **60 Hz und 165 Hz** (kein 120-Hz-Modus)
- Windows 11 Pro 26H2 (Build 26300), Modern Standby, Schnellstart aus, VBS/HVCI und BitLocker aktiv

## Problem
Unter *Einstellungen → System → Strom und Akku → Energieempfehlungen* gibt es die Empfehlung
**„Verringern Sie Ihre Bildwiederholfrequenz auf 60 Hz, um Energie zu sparen“**. Angewendet läuft das Display mit 60 Hz.
Nach einem Neustart oder dem Aufwachen aus dem Standby läuft es aber wieder mit 165 Hz. Am Netz will man umgekehrt 165 Hz.

## Ursache
- Windows kennt **eine** Bildwiederholrate pro Display, keine getrennte für Akku und Netz. Die Energieempfehlung setzt
  diesen einen Wert einmalig auf 60 Hz. Im Energieplan (`SUB_VIDEO`) gibt es keine Einstellung dafür,
  „Dynamische Bildwiederholrate“ ist mangels passender Modi nicht aktiv.
- Gespeichert wird der Modus in der Anzeigekonfiguration von Windows
  (`HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Configuration`, nur für SYSTEM lesbar).
- Wer ihn nach Neustart/Aufwachen zurückstellt (Windows-Anzeigekonfiguration oder AMD-Treiber), ließ sich nur lesend
  nicht eindeutig klären. Der Fix ist davon unabhängig: Er prüft nach jedem relevanten Ereignis und korrigiert bei Bedarf.

Relevante Ereignisse (Systemprotokoll):

| Ereignis | Bedeutung |
|---|---|
| Kernel-Power 105 | Wechsel der Stromquelle (Daten: `AcOnline=true/false`) |
| Kernel-Power 507 | Ende von Modern Standby |
| Power-Troubleshooter 1 | Aufwachen aus Standby/Ruhezustand |
| Anmeldung, Entsperren | Sitzungsereignisse (Aufgabenplanung) |

## Der Fix
[`refresh-rate-power.ps1`](refresh-rate-power.ps1) (Windows PowerShell 5.1):

1. Ermittelt das **interne** Display (`QueryDisplayConfig`, Ausgabetechnik intern/eDP) und die Stromquelle (`GetSystemPowerStatus`).
2. Soll: Akku **60 Hz**, Netz **höchste angebotene Rate** (hier 165 Hz). Einstellbar über `-DcHz` / `-AcHz`.
3. **Nur wenn Ist ≠ Soll** wird die Rate per `ChangeDisplaySettingsEx` gesetzt (Auflösung und Farbtiefe bleiben gleich,
   Wert wird gespeichert). Prüfung sofort, nach 5 s und nach 20 s, weil Treiber den Modus kurz nach dem Aufwachen ändern können.
4. Jede Prüfung landet in `%LOCALAPPDATA%\NbookHxRefreshRate\refresh-rate.log`.

Fünf geplante Aufgaben im Ordner `\NbookHxRefreshRate\` starten das Skript, je eine pro Auslöser, damit das Log den Anlass zeigt:
`Anmeldung`, `Entsperren`, `Stromquelle-KP105`, `Aufwachen-KP507`, `Aufwachen-PT1`. Feuern mehrere gleichzeitig
(beim Aufwachen üblich), laufen sie über einen Mutex nacheinander.

**Warum nicht als SYSTEM:** Anzeigemodi gehören zur Benutzersitzung. Eine SYSTEM-Aufgabe läuft in Sitzung 0 und kann das
Display der angemeldeten Sitzung nicht umstellen. Die Aufgaben laufen daher als angemeldeter Benutzer, **nicht erhöht**.
Damit kein Konsolenfenster aufblitzt, startet PowerShell über `conhost.exe --headless`.
Keine Treiber, keine Hardwarezugriffe, nur `user32`/`kernel32`.

### Installation (als Administrator)
```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1            # Akku 60 Hz, Netz max
powershell -ExecutionPolicy Bypass -File .\install.ps1 -AcHz 120  # feste Netzrate, falls das Panel sie anbietet
```
Legt `C:\ProgramData\NbookHxRefreshRate` an (nur SYSTEM/Administratoren dürfen schreiben, Benutzer lesen) und registriert die
Aufgaben für den an der Konsole angemeldeten Benutzer (anderer Benutzer: `-User DOMAIN\Name`).
Probelauf: `Start-ScheduledTask -TaskPath '\NbookHxRefreshRate\' -TaskName Anmeldung`, dann das Log ansehen.
Nur prüfen ohne zu ändern: `refresh-rate-power.ps1 -DryRun`.
Status (nur lesend): `status.ps1` zeigt Aufgaben, Sollwerte, Stromquelle, aktuelle Rate und die letzten Logzeilen;
`status.ps1 -AsJson` liefert das maschinenlesbar für die Oberfläche [../nbook-hx-control](../nbook-hx-control/).

### Entfernen (als Administrator)
```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1            # Log bleibt erhalten
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1 -RemoveLog
```
Die zuletzt gesetzte Rate bleibt bestehen und lässt sich normal in den Anzeigeeinstellungen ändern.

## Test (29.11.2026)
Vollständiges Log: [analysis/data/test-2026-11-29.log](analysis/data/test-2026-11-29.log)

| Test | Ergebnis im Log |
|---|---|
| Akku → Netz → Akku | `Stromquelle-KP105 … Netz: Ist 60 Hz, Soll 165 Hz -> GESETZT (OK), jetzt 165 Hz`, danach `Akku: Ist 165 Hz, Soll 60 Hz -> GESETZT (OK)` |
| Schneller Doppelwechsel | zweiter Lauf wartet auf den ersten und korrigiert auf den neuen Stand |
| Standby und Aufwachen | `Aufwachen-PT1`, `Aufwachen-KP507`, `Entsperren`: 60 Hz = Soll, keine Korrektur nötig |
| Neustart | `Entsperren`/`Anmeldung` nach dem Start: 60 Hz = Soll |

Beim Standby- und Neustarttest stand die Rate bereits richtig (der Fix speichert den gesetzten Wert). Das Zurückspringen
auf 165 Hz trat in diesem Durchlauf nicht auf; tritt es auf, korrigieren die Aufgaben es auf dieselbe Weise wie beim Stromquellenwechsel.
Kernel-Power 105 beim Systemstart (vor der Anmeldung) startet keine Prüfung, weil noch keine Sitzung existiert. Das übernehmen
`Anmeldung` und `Entsperren`.

## Risiken
- Beim Umschalten wird das Bild kurz schwarz (normaler Moduswechsel).
- Wer die Rate von Hand ändert, wird beim nächsten Auslöser wieder auf das Soll gesetzt. Zum Abschalten: `uninstall.ps1`
  oder die Aufgaben in der Aufgabenplanung deaktivieren.
- Bei gesperrtem Bildschirm kann Windows den Moduswechsel ablehnen. Dann steht ein Fehler im Log und `Entsperren` holt es nach.
- Mit nur externem Monitor oder geschlossenem Deckel tut das Skript nichts. Externe Monitore werden nie geändert.
- Nur für dieses Gerät und diese Treiberversion getestet. Bei anderen Panels zuerst `-DryRun` verwenden.
