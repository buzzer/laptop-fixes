# Einfrieren beim Anschließen eines USB-C-Hubs mit externem Monitor (25.12.2026)

## Situation
- Windows gestartet um 09:33. Kurz danach USB-C-Hub im laufenden Betrieb angeschlossen. Am Hub:
  externer 4K-Monitor (AOC U2790B, über DisplayPort Alt Mode), USB-LAN Realtek RTL8153, Webcam (Microsoft LifeCam),
  Tastatur, mehrere USB-Hubs (VIA, Genesys, Terminus).
- Das Bild blieb stehen, Maus und Tastatur reagierten nicht mehr. Harter Neustart um 09:35:59
  (Kernel-Power 41, Bugcheck 0, kein Bluescreen).

## Befund
| Zeit | Ereignis |
|---|---|
| 09:35:24 | Live-Abbild des Grafiksystems **0x193 VIDEO_DXGKRNL_LIVEDUMP**, Grund (Arg1) **0x810**. Klein: `C:\Windows\LiveKernelReports\WATCHDOG\WATCHDOG-20261225-0935.dmp` (1,3 MB), voll: 2,35 GiB (gelöscht) |
| 09:35:59 | Neustart nach hartem Aus |
| danach | Mit angeschlossenem Hub läuft alles, der externe Monitor wird erkannt. Ein Gerät am Hub meldet „Fehler beim Anfordern einer Gerätebeschreibung“ (`USB\VID_0000&PID_0002`) |

Keine WHEA-Ereignisse, keine USB4-/USB-Fehler im Protokoll vor dem Einfrieren.

## Bewertung
Beim Einbinden des externen Monitors im laufenden Betrieb muss die Radeon 680M die Anzeige neu aufbauen. Dabei hat das
Grafiksystem (dxgkrnl/`amdkmdag.sys`) gehangen und selbst ein Live-Abbild geschrieben. Den genauen Grund 0x810 lässt
sich ohne passende Symbole für Build 26300.9974 nicht weiter aufschlüsseln.

Das passt zu den GPU-Hängern 0x141 unter LM-Studio-Last ([../README.md](../README.md)): Die GPU bzw. der SoC hängt nicht
nur unter Rechenlast, sondern auch bei einem Wechsel der Anzeigekonfiguration. Der USB-Teil des Hubs ist nicht beteiligt.

## Abhilfe
- Hub bzw. externen Monitor **bei ausgeschaltetem oder schlafendem Rechner** anschließen und erst dann starten oder aufwecken.
- Das nicht erkannte USB-Gerät am Hub (Kabel, Port oder Gerät) gesondert prüfen. Für die Stabilität ist es nicht relevant.
