# SSD-Hänger (Storport 557): Untersuchung vom 29.11.2026

Auftrag: [PROMPT-SSD-Haenger.md](PROMPT-SSD-Haenger.md). Werkzeuge: [tools/nvme-power-state.ps1](tools/nvme-power-state.ps1),
[tools/storport-wait-vs-resume.ps1](tools/storport-wait-vs-resume.ps1), [tools/crash-timeline.ps1](tools/crash-timeline.ps1).

## Ergebnis in Kürze
Die Storport-Meldungen „An IO took more than 30000 ms to complete“ sind auf diesem Gerät **keine echten SSD-Hänger**,
sondern sehr wahrscheinlich ein **Messfehler von Storport nach dem Aufwachen** aus dem Ruhezustand bzw. Standby.
Die SSD hat die betroffenen Aufträge sofort beantwortet (`RequestDuration_ms = 0`). Gezählt wurde nur eine angebliche
Wartezeit, die genau der Zeit seit dem letzten Aufwachen entspricht.

## Belege
1. **Ereignisdaten** (Beispiel 29.11.2026 15:07:54): `RequestDuration_ms = 0`, `WaitDuration_ms = 74898`, `Command = 40`
   (READ 10), `QueueDepth = 3`. Die SSD war also nicht langsam, der Auftrag soll 75 s in der Warteschlange gelegen haben.
2. **Abgleich mit dem Aufwachen** (`storport-wait-vs-resume.ps1`, 20.–29.11.): In **25 von 34** Ereignisgruppen ist die
   Wartezeit auf ±25 s gleich der Zeit seit dem letzten Aufwachen (Kernel-Power 107), auch bei Werten wie **74 339 s (20,6 h)**,
   **67 503 s** oder **38 790 s**. Ein Lesevorgang, der 20 Stunden wartet, während das System normal läuft, ist nicht real.
3. Die übrigen 9 Gruppen haben eine **unplausible Bearbeitungszeit** (`RequestDuration_ms` bis 71 402 113 ms = 19,8 h, oder
   ≈ Zeit seit dem Start, z. B. 167 876 ms bei 167 s Laufzeit). Auch das sind Zeitstempel-Artefakte.
4. **SSD-Zustand**: SMART PASSED, 0 Datenfehler, 1 % Verschleiß, Kurztest ohne Fehler, nie über der Warntemperatur.
5. **PCIe**: SSD (MAXIO MAP1202, `PCI\VEN_1E4B&DEV_1202`) am Root Port 0:2.4, Link Gen3 x4 = Maximum, AER vorhanden,
   keine WHEA-Meldung für diesen Port. Die korrigierten PCIe-Fehler (WHEA 17, 01.–21.11.) betreffen Root Port 0:2.2 =
   **Realtek-8821CE-WLAN**, nicht die SSD.
6. **APST** ist laut Get Features 0x0C wirklich aus (DW0 = 0), SSD in PS0. Die Meldungen kamen davor und danach gleich →
   die Energiesparzustände spielen keine Rolle.
7. Im System-Log keine Fehler von `stornvme`, `disk` oder `storport` (Resets, Zeitüberschreitungen) in 10 Tagen.

## Was das für das Einfrieren am 28.11. bedeutet
Das Einfrieren um 19:35–19:38 (Dienste hängen, Registrierungs-Schreibfehler, NTFS 55) hatte **keine** Storport-557-Meldung.
Es begann 4 Minuten nach einem harten Reset (GPU-Hänger unter LM Studio). Wahrscheinlicher sind Folgen des harten
Resets (113 unsichere Abschaltungen laut SMART, Dateisystem nicht sauber geschlossen) oder ein weiterer GPU-Hänger ohne Bericht.
Die frühere Einschätzung „SSD hängt > 30 s“ ist damit **überholt**.

## Empfehlungen
- Maßnahme `NvmeApst` ist **nicht nötig** (bleibt optional in `apply.ps1`).
- Dateisystem nach den vielen harten Resets prüfen: `chkdsk C: /scan`, bei gemeldeten Fehlern `chkdsk C: /f` mit Neustart.
- Storport 557 nach dem Aufwachen ignorieren, solange `RequestDuration_ms` klein ist und die Wartezeit der Zeit seit dem
  Aufwachen entspricht (`storport-wait-vs-resume.ps1`).
- Echte SSD-Probleme würden sich zeigen als: `RequestDuration_ms` > 30 000 ohne passendes Aufwachen, `stornvme`-Resets
  (System-Log), Anstieg von „Media and Data Integrity Errors“ oder Warnungen in `smartctl -x`.
