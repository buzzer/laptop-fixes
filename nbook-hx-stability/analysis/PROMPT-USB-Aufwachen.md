# Prompt: Laptop wacht aus dem Ruhezustand über USB wieder auf

Für Claude Code Desktop, Modell Sonnet 5.5, Arbeitsverzeichnis `C:\Tools\laptop-fixes`.

> Untersuche und behebe, warum das Nbook HX kurz nach dem Ruhezustand von selbst wieder aufwacht. Eine neue Maßnahme soll
> in Nbook HX Control schaltbar sein.
>
> **Gerät und Umfeld:** Siehe `nbook-hx-stability/README.md` (Abschnitt „Gerät“). Modern Standby ist abgeschaltet
> (`PlatformAoAcOverride = 0`, siehe `nbook-hx-power-settings`), Energiesparen bedeutet hier Ruhezustand (S4). Die
> Power-Taste ist auf Ruhezustand gestellt. Am Schreibtisch hängt der Laptop an USB-Geräten (USB-LAN-Adapter, Maus, ggf. Dock
> oder Hub). Frag mich am Anfang, was genau angeschlossen ist und ob ein Dock oder Hub dazwischen sitzt.
>
> **Beobachtung (10.12.2026):** Zweimal hintereinander Ruhezustand per Startmenü. Jedes Mal wachte der Laptop nach etwa 70 s
> von selbst auf.
> - Kernel-Power 42 09:48:34 und 09:50:04, beide `TargetState=5 EffectiveState=5` (S4).
> - Power-Troubleshooter 1: Quelle 09:49:45 „Device -USB Root Hub (USB 3.0)“, 09:51:17 „Unknown“.
> - Dasselbe schon am 09.12. 21:02 (USB Root Hub), also bevor die Ladegrenze installiert war. Viele frühere Aufwachvorgänge
>   melden „Unknown“, das ist auch beim Aufwachen per Taste so und sagt allein nichts.
> - `powercfg /devicequery wake_armed`: Realtek USB GbE Family Controller (`USB\VID_0BDA&PID_8153`), USB4-Stammrouter (2×),
>   Realtek 8821CE WLAN, HID-konforme Maus (001) (`HID\VID_046A&PID_B103`, vermutlich Funkempfänger), FocalTech Fingerprint reader.
> - `powercfg /lastwake` lieferte keine Quelle. `powercfg /waketimers` braucht Administratorrechte und wurde nicht geprüft.
> - Hauptverdacht: Der USB-LAN-Adapter weckt bei Netzwerkverkehr (Wake on Pattern / Magic Packet), oder der Mausempfänger meldet
>   eine Bewegung.
>
> **Vorgehen:**
> 1. **Nur lesend auswerten:** alle Power-Troubleshooter-1- und Kernel-Power-42/107-Ereignisse der letzten 14 Tage. Quelle und
>    Dauer im Ruhezustand je Vorgang. Dazu die Energie- und Wake-Eigenschaften der Geräte aus `wake_armed`: Registry
>    `HKLM\SYSTEM\CurrentControlSet\Enum\…\Device Parameters` und die erweiterten Eigenschaften des RTL8153
>    (`Get-NetAdapterAdvancedProperty`, `Get-NetAdapterPowerManagement`: Wake on Magic Packet, Wake on Pattern, Link-Änderung).
>    Was Administratorrechte braucht (`powercfg /waketimers`, `/devicequery wake_from_any`), bitte als Befehl für mich ausgeben.
> 2. **Gezielt testen, ein Faktor nach dem anderen**, jeweils mit mir: Ruhezustand ohne LAN-Kabel, ohne Mausempfänger,
>    ohne Dock oder Hub. Mindestens 5 min pro Versuch. Danach `powercfg /lastwake` und die Ereignisse auswerten. Erst die
>    Ursache belegen, dann ändern.
> 3. **Maßnahme vorschlagen und erst nach meiner Zustimmung umsetzen.** Bevorzugt nur die belegte Ursache abschalten, z. B.
>    `powercfg /devicedisablewake "<Gerät>"` oder Wake on Pattern beim USB-LAN-Adapter aus, Magic Packet bleibt an. Die
>    Power-Taste muss den Laptop immer wecken können, die eingebaute Tastatur möglichst auch. Keine BIOS-, Firmware- oder
>    Treiberänderungen.
> 4. **Umsetzung als neue Maßnahme `UsbWake`** im Fix `nbook-hx-power-settings`, im Stil der vorhandenen Maßnahmen
>    (`EnergySaver` ist das jüngste Beispiel):
>    - `apply.ps1 -Measures UsbWake` speichert die Ausgangswerte in `C:\ProgramData\NbookHxPower\state.json`.
>    - `uninstall.ps1 -Measures UsbWake` stellt sie wieder her.
>    - `status.ps1 -AsJson` liefert Ist und Soll.
>    - In `nbook-hx-control/NbookHxControl.ps1` einen Katalogeintrag in der Gruppe „Energie“ ergänzen. Danach muss
>      `NbookHxControl.ps1 -NoShow` die Zählprüfung bestehen (Katalog dann 17).
>    - Geräte über die Hardware-ID finden, nicht über den Anzeigenamen, denn der ist lokalisiert und hat Zusätze wie „(001)“.
>      Ein fehlendes Gerät (Adapter abgesteckt) darf kein Fehler sein.
>    - Dateikonventionen: neue .ps1-Dateien in UTF-8 mit BOM und CRLF. Bestehende Dateien in `nbook-hx-power-settings` sind
>      ASCII ohne BOM, das soll so bleiben (keine Umlaute hineinschreiben). .md mit LF.
> 5. **Prüfen:** Ich klicke in Nbook HX Control auf „Einschalten“ (UAC). Dann zweimal Ruhezustand mit allen Geräten
>    angeschlossen, je mindestens 10 min: Er darf nicht von selbst aufwachen. Power-Taste und, falls gewünscht, Tastatur
>    wecken weiterhin. Zum Schluss „Ausschalten“ testen und wieder einschalten.
> 6. **Dokumentieren:**
>    - Befund und Tests in `nbook-hx-stability/analysis/USB-Aufwachen.md`.
>    - Neue Zeile in der Maßnahmentabelle von `nbook-hx-power-settings/README.md`.
>    - Einen Satz in `nbook-hx-charge-limit/README.md` unter „Test (10.12.2026)“ ergänzen, dass das Aufwachen behoben ist
>      (mit Verweis).
>
> **Regeln:**
> - Vor jeder Änderung am System nachfragen. Alles, was Administratorrechte braucht, klicke oder starte ich selbst.
> - Auf einem Branch `feature/usb-wake` arbeiten und mit englischen Commit-Nachrichten committen.
> - Pushen, Pull Request oder Merge nur nach Rückfrage.
