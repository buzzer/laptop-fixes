# Laptop-Fixes

Sammlung von Workarounds für Firmware- und Treiberprobleme einzelner Notebooks.
Jeder Fix liegt in einem eigenen Ordner mit README (Problem, Ursache, Installation, Entfernen, Risiken).

| Ordner | Gerät | Problem |
|---|---|---|
| [nbook-hx-control](nbook-hx-control/) | Nbook HX (Platine EM_APX938_V2.0, Ryzen 9 6900HX) | Oberfläche zum Ein-/Ausschalten aller Fixes mit Statusanzeige |
| [nbook-hx-charge-limit](nbook-hx-charge-limit/) | Nbook HX (Platine EM_APX938_V2.0, Ryzen 9 6900HX) | Keine Ladegrenze in BIOS/EC; Fix begrenzt das Laden auf 80 % über eine von Node-RED geschaltete Steckdose (Eve Energy über HomeKit: Homebridge/mqttthing, Apple TV) |
| [nbook-hx-ec-fan-wake](nbook-hx-ec-fan-wake/) | Nbook HX (Platine EM_APX938_V2.0, Ryzen 9 6900HX) | Lüfter regeln nach Modern Standby / Ruhezustand nicht mehr hoch (CPU bis ~100 °C) |
| [nbook-hx-power-settings](nbook-hx-power-settings/) | Nbook HX (Platine EM_APX938_V2.0, Ryzen 9 6900HX) | Bildschirm aus schickt das System in den Modern Standby und unterbricht lange Aufgaben; Fix schaltet Modern Standby ab, Ruhezustand nur auf Akku nach 30 min |
| [nbook-hx-refresh-rate-power](nbook-hx-refresh-rate-power/) | Nbook HX (Platine EM_APX938_V2.0, Ryzen 9 6900HX) | Bildwiederholrate springt nach Neustart/Standby zurück; Fix setzt 60 Hz auf Akku, 165 Hz am Netz |
| [nbook-hx-stability](nbook-hx-stability/) | Nbook HX (Platine EM_APX938_V2.0, Ryzen 9 6900HX) | Harte Resets unter GPU-Last, Bluescreen 0x133 beim Aufwachen, Einfrieren; Maßnahmen, Analyse und Checkliste für Neuinstallation |

> **Hinweis:** Die Fixes greifen teils direkt auf Hardware (Embedded Controller) zu. Sie sind für genau die
> genannten Geräte und Firmware-Stände getestet. Auf anderen Geräten nicht ungeprüft verwenden.

## Lizenz
[MIT](LICENSE). Nutzung auf eigenes Risiko, ohne Gewähr.
