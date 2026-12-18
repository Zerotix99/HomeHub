# HomeHub iOS (SwiftUI) — Smart Home, JellyControl Pro, Deal Radar & LiveContainer/JIT

100 % native SwiftUI iOS-App (optimiert für **iPhone 17 Pro**, iOS 17–27+), die dein komplettes Raspberry-Pi-4-Ökosystem in einer App vereint:
* **🏠 Mein Zuhause:** HomeKit-Style Steuerung für WiZ v2 Lampen, Aqara E1 Rollo (0–100 %), Kasa Heizung, Refoss Smart Plugs mit Live-Watt & 14-Tage-Chart, TV/Media/Echo Show 5 sowie Automationen & native iOS Push-Benachrichtigungen (ohne Duplikate).
* **⚡ JellyControl Pro:** Live-Status, Apple Charts Watt-Sparkline, CPU/GPU/RAM-Telemetrie, Wake-on-LAN, Jellyfin-Direktstart, HomeServer ↔ Gaming Switch, DarkRoom RGB, Ruhezustand (0W) & alle 10 Dienste.
* **🏷️ Deal Radar:** Alle Kleinanzeigen-Deals mit Score & Preisdrop-Tracking, Favoriten/Kontaktiert/Archiv/Notizen, Schnellscan & **Tiefenscan**, **Neues Gerät hinzufügen**, Ruhezeit (Quiet Hours) und **Preisspannen-Verwaltung**.
* **🔌 System & Tailscale JIT:** Automatisches Tailscale ↔ WLAN Routing (`100.100.2.103` ↔ `192.168.0.90` + `raspberrypi4.local`), Live **7-Tage Signing-Monitor** für alle 3 Free-Slots (`LiveContainer`, `StikDebug`, `HomeHub`), **1-Tap LiveContainer JIT-Apps** (`MeloNX`, `DolphiniOS`, `Manic EMU`, `Henge`, `MeloCafe`, `Andarium`, `Amethyst`), Pi **Anisette v3 (`:6969`)**, **Tailscale SideStore-VPN (`10.7.0.1`)**, **SideJITServer (`:9191`)** und **Face ID-geschützter Notfall Power-Cycle**.

---

## 🚀 Fertige `HomeHub.ipa` bauen (GitHub Actions)
Push auf `main` triggert automatisch [`.github/workflows/build-ipa.yml`](.github/workflows/build-ipa.yml) auf macOS und veröffentlicht die neue **`HomeHub.ipa`** unter **GitHub Releases** (`Zerotix99/HomeHub`).

---

## 📱 Sideloading & Auto-Refresh mit LiveContainer + SideStore & Raspberry Pi 4

### 1. LiveContainer + SideStore (Nightly) + Tailscale (`10.7.0.1`)
* **Slot 1:** `LiveContainer+SideStore.ipa` (Nightly über `iloader v2.4.5+`) — enthält SideStore + unbegrenzte Container-Apps.
* **Slot 2:** `StikDebug` (für Hardware-JIT auf iOS 26+/27 A19 Pro; bei Update in SideStore *„Remove App Extensions“* wählen oder via `iloader` installieren).
* **Slot 3:** `HomeHub` (nativer Slot für zuverlässiges `BackgroundKeepAlive` & Lockscreen-Benachrichtigungen).
* **Anisette v3 auf deinem Pi 4:**
  * Über Tailscale: `http://100.100.2.103:6969`
  * Im Heim-WLAN: `http://192.168.0.90:6969`
  * *(On-Device Anisette in SideStore deaktiviert lassen, um `-45063`-Fehler zu vermeiden.)*
* **Tailscale SideStore-VPN:** Dein Pi stellt über `sidestore-vpn` das Subnetz `10.7.0.1` im Tailnet bereit — dadurch funktioniert SideStore-Refresh direkt bei aktivem Tailscale (auch unterwegs per 5G/LTE mit aktiviertem *Cellular Refresh*).

### 2. Vollautomatisches Re-Signing im Schlaf (iOS Kurzbefehl)
Erstelle in der Apple **Kurzbefehle-App → Automation → + → Tageszeit** (z. B. täglich **04:00 Uhr**, „Sofort ausführen“):
1. **Tailscale verbinden** (falls nicht bereits aktiv)
2. **2 Sekunden warten**
3. **LiveContainer → Refresh All Apps**

Damit bleiben **LiveContainer**, **StikDebug** und **HomeHub** dauerhaft signiert – komplett ohne PC!
