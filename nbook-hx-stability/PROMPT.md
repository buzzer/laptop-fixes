# Prompt, mit dem dieser Ordner erstellt wurde

> Bringe alle in der Absturzanalyse (18.–29.11.2026) umgesetzten und hilfreichen Maßnahmen für das Nbook HX in das Repo
> `laptop-fixes`, als eigenen Ordner nach dem Muster der bestehenden Fixes (README mit Gerät, Problem, Ursache, Fix,
> Installation, Entfernen, Risiken).
>
> Anforderungen:
> 1. Jede Maßnahme nachvollziehbar dokumentieren: Was wird geändert, warum (Befund mit Datum), Status (wirksam,
>    unklar, nicht wirksam) und wie man sie zurücknimmt.
> 2. Getestete und wieder verworfene Ansätze (z. B. CPU-Boost aus, PCIe-Energiesparen aus, ältere Grafiktreiber,
>    TDR-Verlängerung) mit Ergebnis festhalten, damit sie nicht erneut ausprobiert werden müssen.
> 3. Nach einer Windows-Neuinstallation sollen sich alle Maßnahmen wiederholbar umsetzen lassen:
>    - `apply.ps1` setzt die Maßnahmen idempotent um (einzeln wählbar, `-WhatIf`), merkt sich die Ausgangswerte,
>    - `uninstall.ps1` stellt die Ausgangswerte wieder her,
>    - `status.ps1` prüft nur lesend, welche Maßnahmen aktiv sind,
>    - eine Checkliste für die Schritte, die sich nicht skripten lassen (Treiberversionen, BIOS-/AMD-Software-Einstellungen,
>      Diagnosewerkzeuge).
> 4. Die Diagnosewerkzeuge aus der Analyse (Absturz-Zeitleiste, HWiNFO-Log-Auswertung, LM-Studio-Korrelation,
>    Dump-Auswertung mit WinDbg) als Skripte unter `analysis/tools` ablegen.
> 5. Den Analysebericht unter `analysis/` ablegen, ohne persönliche Daten (Benutzernamen, Seriennummern, Pfade).
> 6. Skripte für Windows PowerShell 5.1, nur ASCII im Code, CRLF laut `.gitattributes`.
> 7. Root-README um den neuen Ordner ergänzen.
