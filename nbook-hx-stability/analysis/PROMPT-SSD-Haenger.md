# Prompt: Untersuchung der SSD-Hänger (Storport 557)

> Untersuche, warum die NVMe-SSD des Nbook HX zeitweise Ein-/Ausgaben länger als 30 Sekunden nicht beantwortet
> (Storport-Operational Id 557 „An IO took more than 30000 ms to complete“, Id 554 „Queued IO exceeded threshold“).
> Folgen: Einfrieren (Maus steht), Registrierungs-Schreibfehler (Kernel-General 6), NTFS 55 auf C:.
>
> Bekannt:
> - SSD „1TB SSD“, MAXIO-Controller (PCI 0x1e4b), Firmware SN13126, NVMe 1.4, SMART fehlerfrei, Kurztest ohne Fehler,
>   Temperatur nie über der Warnschwelle, 1 % Verschleiß, 113 unsichere Abschaltungen.
> - APST ist per Energieoption abgeschaltet und laut Get Features 0x0C wirklich aus (DW0 = 0, SSD in PS0). Die Hänger
>   traten danach weiter auf → APST ist nicht die Ursache.
> - Parallel gibt es GPU-Hänger (0x141, `amdkmdag.sys`) und harte Resets unter LM-Studio-GPU-Last.
>
> Vorgehen (nur lesend, keine Firmware-Updates, kein Schreiben auf die SSD außer normalem Betrieb):
> 1. Alle Storport-Ereignisse 554/557/549/524 der letzten Tage mit Ereignisdaten auslesen (Befehl, Latenz, Gerät).
> 2. Zeitpunkte abgleichen mit: Start/Aufwachen/Ruhezustand, LM-Studio-Ladevorgängen (große Modelldateien lesen),
>    Defender-Scans, Windows Update, WSL/Hyper-V-Start, GPU-Watchdog-Berichten, Abstürzen.
> 3. PCIe-Ebene prüfen: Lage der SSD (Root Port), WHEA-Ereignisse zum selben Root Port, Link-Geschwindigkeit/-Breite,
>    Treiber `stornvme.sys` und Storport-Einstellungen.
> 4. Bewertung: Wahrscheinlichste Ursache, Belege, Unsicherheiten, nächste Tests (z. B. Lasttest nur auf der SSD,
>    Firmware-Update beim SSD-Hersteller anfragen, SSD-Tausch).
> 5. Ergebnis in `analysis/SSD-Haenger.md` festhalten, neue Werkzeuge unter `analysis/tools` ablegen.
