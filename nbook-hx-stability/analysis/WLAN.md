# WLAN-Adapter Realtek 8821CE: Auffälligkeiten (Stand 04.12.2026)

## Gerät
- Realtek 8821CE Wireless LAN 802.11ac PCI-E NIC, Treiber `rtwlane.sys` 2024.10.231.0 (11.05.2025), WDI-Treibermodell (`wdiwifi.sys`)
- Am PCIe-Root-Port **0:2.2** (`PCIROOT(0)#PCI(0202)#PCI(0000)`). Die SSD hängt getrennt davon an 0:2.4.
- Bluetooth auf demselben Kombi-Chip: Realtek Bluetooth Adapter 1.9.1041.3004 (25.11.2021)
- Neuerer WLAN-Treiber aus vertrauenswürdiger Quelle nicht gefunden (HP-Softpaq hat dieselbe Version 2024.10.231.0).

## Befunde

| Datum | Ereignis | Bedeutung |
|---|---|---|
| 01.11., 02.11., 10.11., 21.11. | **WHEA 17** „korrigierter Hardwarefehler“, PCI Express Root Port 0:2.2, Advanced Error Reporting | Fehlerhaftes Paket auf der PCIe-Leitung zur WLAN-Karte, von der Hardware erkannt und wiederholt. Kein Datenverlust. Vier Meldungen pro Monat sind harmlos; typisch für PCIe-Energiesparmodi mit Realtek-Karten oder einen nicht ganz festen Kontakt |
| 16.11.–29.11. (12×) | **NDIS 10317** „Microsoft Wi-Fi Direct Virtual Adapter … Fatal error: The miniport has failed a power transition to operational power“ | Der virtuelle Wi-Fi-Direct-Adapter kommt nach dem Aufwachen nicht zurück. Die WLAN-Verbindung selbst ist nicht betroffen |
| 04.12. 18:42:47 | **LiveKernelEvent 0x15E** BUGCODE_NDIS_DRIVER_LIVE_DUMP, Arg1 = 0x25 (NDIS_BUGCHECK_WATCHDOG), Arg2 = 0x23 (**MINIPORT_OID**), Arg4 = OID **0x0E01017A** | 38 s nach dem Aufwachen (18:42:09) hat der WLAN-Treiber eine Steueranfrage (vermutlich ein WDI-Befehl) nicht beantwortet. Windows schrieb ein Live-Abbild und setzte die Verbindung zurück. Kein Absturz |

Ablauf am 04.12.:

| Zeit | Ereignis |
|---|---|
| 18:42:08 | WLAN-AutoConfig 11004: Funksicherheit angehalten (Aufwachen) |
| 18:42:46 | 8003: Verbindung getrennt |
| 18:42:47 | NDIS-Watchdog-Abbild 0x15E (klein: `LiveKernelReports\NDIS\`, voll: 2,36 GiB) |
| 18:42:54 | 8002: erster Verbindungsversuch gescheitert |
| 18:43:04 | 8001: wieder verbunden |

→ etwa **eine Minute ohne Netzwerk** nach dem Aufwachen. Die Windows-Meldung „Hardwarefehler“ ist die allgemeine Anzeige für solche Live-Abbilder.

Mit den GPU-Hängern (0x141), den harten Resets und dem Bluescreen 0x133 (GPIO) besteht kein erkennbarer Zusammenhang.

## Maßnahmen
| Maßnahme | Stand |
|---|---|
| Wi-Fi-Direct-Adapter deaktiviert (Geräte-Manager bzw. `Disable-PnpDevice`, Geräte `…\VWIFIMP_WFD\…`) | umgesetzt 29.11. Folge: kein mobiler Hotspot, kein Miracast. Windows kann den Adapter nach Neustart oder Treiber-Update neu anlegen |
| Vollständiges Live-Abbild `C:\Windows\LiveKernelReports\NDIS-20261204-1842.dmp` (2,36 GiB) gelöscht | umgesetzt 04.12. (kleines Abbild bleibt) |
| WLAN-Energiesparen abschalten (Geräte-Manager → WLAN-Adapter → Energieverwaltung: „Computer kann das Gerät ausschalten“ aus; Energieoptionen → Drahtlosadaptereinstellungen → Energiesparmodus: Höchstleistung) | **nicht umgesetzt**, Option falls die Hänger nach dem Aufwachen häufiger werden |

Rückgängig Wi-Fi Direct: Geräte-Manager → Ansicht → „Ausgeblendete Geräte anzeigen“ → Netzwerkadapter →
„Microsoft Wi-Fi Direct Virtual Adapter“ → „Gerät aktivieren“.

## Auswertung
Das kleine Abbild lässt sich mit [tools/analyze-dump.ps1](tools/analyze-dump.ps1) lesen. `!ndiskd` braucht passende
ndis-Symbole, die für Build 26300.9974 nicht vorlagen. Den betroffenen Miniport zeigen daher nur Code und Ablauf.
