# Nbook HX: wacht kurz nach dem Ruhezustand von selbst auf

Stand 10.12.2026. **Ursache nicht belegt**, Mit der Maßnahme `UsbWake` in einem Test nicht mehr aufgetreten.

## Beobachtung
Zweimal Ruhezustand per Startmenü, beide Male nach gut 70 s von selbst wieder wach:

| Ruhezustand | Aufgewacht | Quelle (Power-Troubleshooter 1) |
|---|---|---|
| 10.12. 09:48:33 | 09:49:45 (72 s) | USB Root Hub (USB 3.0) |
| 10.12. 09:50:03 | 09:51:17 (74 s) | Unknown |

## Auswertung (nur lesend)
- Alle Ruhezustände der letzten 14 Tage waren S4 (`TargetState=5 EffectiveState=5`).
- „USB Root Hub (USB 3.0)“ als Quelle auch am 28.11., 29.11., 03.12., 04.12. und 09.12., dort aber erst nach 16 min bis
  3 h; das kann Bedienung gewesen sein. „Unknown“ steht auch beim Wecken per Taste und sagt allein nichts.
- Nicht jedes Mal: In der Nacht zum 10.12. blieb der Laptop gut 10 h im Ruhezustand.
- **Weckzeitgeber** sind am Netz und auf Akku deaktiviert (`SUB_SLEEP/RTCWAKE = 0`).
- **Aufbau am Schreibtisch:** Dock/Hub-Kette an einem Root Hub mit USB-LAN-Adapter (`VID_0BDA&PID_8153`, ohne Kabel),
  kabelgebundener Cherry-Maus (`VID_046A&PID_B103`), Apple-Tastatur, RØDE NT-USB Mini und LifeCam.
- **Durften wecken:** USB-LAN-Adapter (Magic Packet, Pattern, Link-Änderung an), FocalTech-Fingerabdruckleser, Touchpad,
  zwei USB4-Stammrouter, WLAN (Realtek 8821CE).
- **Cherry-Maus und Apple-Tastatur dürfen nicht wecken.** Die „HID-konforme Maus (001)“ in
  `powercfg /devicequery wake_armed` ist das eingebaute Touchpad (`HID\PNP0C50&Col01`).

## Entscheidung
Keine Einzeltests (Wunsch: ohne Test). Nur die Power-Taste soll wecken. `UsbWake` in
[../../nbook-hx-power-settings](../../nbook-hx-power-settings/) nimmt USB-LAN-Adapter, Fingerabdruckleser, Touchpad,
beiden USB4-Routern und dem WLAN die Weckfunktion.

Der USB-LAN-Treiber meldet über `MSPower_DeviceWakeEnable` nach dem Abschalten weiter `True`. `status.ps1` wertet deshalb
zusätzlich `Device Parameters\WDF\WakeFromSleepState` aus, das zu `powercfg /devicequery wake_armed` passt.

## Prüfung (10.12.2026, nach einem Test abgeschlossen)
| Test | Ergebnis |
|---|---|
| 1: 10.12. 18:10:17, alle Geräte angeschlossen | blieb aus, geweckt um 19:04:53 (55 min); `wake_armed`: keine Geräte |
| Power-Taste und Anmeldung per Fingerabdruck nach dem Wecken | gehen |

Nicht geprüft:
- Ein zweiter Ruhezustand-Test. Das Aufwachen trat auch vorher nicht jedes Mal auf, ein Durchlauf ist daher nur ein
  schwacher Beleg.
- „Ausschalten“: ob die Weckfunktion damit zurückkommt, vor allem beim USB-LAN-Adapter (siehe oben).

Wacht der Laptop trotzdem auf, löst vermutlich das Dock oder ein Hub selbst das Wecken aus. Dann als Nächstes:
Ruhezustand mit abgezogenem Dock.
