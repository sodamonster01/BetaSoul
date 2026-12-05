# Azeroth Meteorology

**An EVE-style local macro-economy observatory, auction terminal, dynamic farm heatmap, loot valuation engine, and gear upgrade finder for World of Warcraft: Forever (`1.60.1`).**

Zero external libraries (no Ace3 / LibStub / LibDBIcon), zero `COMBAT_LOG_EVENT_UNFILTERED`, zero idle `OnUpdate` loops, and 100% ToS-compliant (all purchases, listings, and actions require manual hardware clicks).

**Links:** [CurseForge](https://www.curseforge.com/wow/addons/azeroth-meteorology) · [GitHub](https://github.com/sodamonster01/BetaSoul) · [Patreon](https://www.patreon.com/Vaehl)

## Features
- **Modular Breaker Panel (Top-Right Gear Icon / `/am breakers`):** Fully modular — flip any of 16 features ON (green) or OFF (grey) on the fly with detailed hover explanations plus 1-click **`ALL ON`** and **`MINIMAL`** presets to strip the addon down to bare bones whenever you like.
- **Market Observatory (`/am`):** Rolling median & quartile bands, spike-resistant Trimmed Gathering Basket Index, Weather Fronts (`SURGE`, `FLOOD`, `DRAIN`, `DISLOC`), Buy/Sell Barometer, Weekday & Time-of-Day Price Tides, Supply Burn Velocity, Shopping Deal Alerts (`/am target`) with chat pings, interactive texture-canvas price charts, and `STD | WIDE | MAX` + drag-resize window presets.
- **Market Scanners:** Non-blocking frame-sliced **`FULL AH`** (`ReplicateItems`) indexer, **`RESTOCK`** level-scaled town-run essentials with live stack quoting, **`FLIP`** overflooded mean-reversion finder, **`FLIP -> AIR GAP`** live commodity order-book air-gap scanner, and **`DE SNIPE`** auto-calibrating disenchant & vendor-floor snipe finder plus **Target-Mat DE Sourcing (`MAT: ALL` / `/am de soul dust`)**.
- **Dynamic 20×20 Farm Silver/Hr Heatmap (`HEAT` Overlay & `/am heat`):** Logs open-world kills & active farming pace into a 20×20 zone grid, recomputes live **silver/hr** dynamically whenever AH prices update (with confidence damping under 10 kills and AoE-safe loot timing), and paints translucent heat tiles below gathering pins on the World Map. Feeds live hotspots to **Chronometry** when installed.
- **All-Professions Craft Profit & Enchanting Integration:** Live `AMCraftProfitBar` & collapsible **`Top Crafts (N)`** side drawer on `ProfessionsFrame` and `TradeSkillFrame`, showing Mat Cost, cross-alt craftable counts, and a 1-click **`Source DE`** shortcut to source missing Dust/Essences/Shards via AH greens.
- **Universal Tooltips & Bag Overlays:** Metallic-colored `Owned (N)` across alts, `Cheapest AH`, `Typical Price`, `Seen Range`, Supply Burn Rate, personal Buy/Sell/Smelt cost basis & lot-accurate flip spreads, Raw Ore vs. Smelted Bar & Bronze/Steel alloy math, `Craft Cost`, Disenchant EV recommendations, Mob EV (`* AZEROTH'S MOST WANTED`), Ore/Herb/Fishing Pool EV hover tooltips, plus compact per-stack value overlays on bag & bank icons (`/am bagvals`).
- **Empire Tracking (`SELL`, `ORDERS`, `LEDGER`, `ASSETS`, `KEEPERS`):** Side-by-side **`List Stack xN`** + **`List All`** on `SELL`, **`CASH OUT`** stash spike finder across all alts, moving-average lot P&L ledger, `MY TRADES` personal scorecard, searchable cross-char `ASSETS` + Net Worth curves (`7D | 30D | ALL`), active AH orders, `KEEPERS` lock vault, World Map Mining/Herb/Fishing Pool pins (`Cu`, `Sn`, `Fe`, `Au`, `Mi`, `Ts`, `Th`, `H`, `Fi`, `Wr`, `Ew`), and Farm Session Gold/hr.
- **Gear Upgrade Finder (`/am gear`):** +2 level lookahead, cross-character Alt Switcher, persistent item metadata cache, and 1-click `+Alert` / `Find`.
- **Logistics Helpers:** Bag Future Gains pill, Shift-draggable `Drop (N)` lowest-trash helper, safe 1-click Merchant `AM Floor`, counter-cyclical Bank `Flood` / `Worth` buttons, and Bank-Alt Mail Dumper (`/am bankalt <Name>`) with **per-character production-profession auto-keepers (`Prof: KEEP` / `Prof: SEND`)** so crafting characters automatically hold onto their own mats.

## Quick Start
1. Install via [CurseForge](https://www.curseforge.com/wow/addons/azeroth-meteorology) or copy the `AzerothMeteorology` folder from [GitHub](https://github.com/sodamonster01/BetaSoul) into `World of Warcraft/_forever_/Interface/AddOns/`.
2. Enable **Azeroth Meteorology** at Character Select.
3. Click the circular **`AM`** icon on the minimap ring (or the AH title-bar dock button) or run `/am` (`/am help` for all commands).

To remove an outlier, select its item in Market, right-click directly on the chart point, and confirm the item, time, and price. Only that item's history point is removed; the basket and chart statistics recalculate. The separate full-scan cache remains unchanged and may still supply current prices or other analytics. Removed samples are retained in SavedVariables for recovery; there is no in-game undo button.

## The Forever Zero-Library Suite
All four addons are 100% standalone, zero-library, zero-CLEU, and share a unified circular minimap ring (`AM` · `VIG` · `CHR` · `CEN`) with optional read-only cross-addon synergies:

| Addon | Focus | Links |
| :--- | :--- | :--- |
| **Azeroth Meteorology** | AH economy, DE snipes, craft profit, gathering pins & live Farm Heatmap | [CurseForge](https://www.curseforge.com/wow/addons/azeroth-meteorology) · [GitHub](https://github.com/sodamonster01/BetaSoul) |
| **Vigilance** | Zero-CLEU World PvP radar, Grudge Book, Rival map pins & BG forecast | [CurseForge](https://www.curseforge.com/wow/addons/vigilance) · [GitHub](https://github.com/sodamonster01/Vigilance) |
| **Chronometry** | Flight/boat router, cross-alt FP matrix, tempo tracker & AM Farm Hotspots | [CurseForge](https://www.curseforge.com/wow/addons/chronometry) · [GitHub](https://github.com/sodamonster01/Chronometry) |
| **Census and Excise** | Passive organic realm demographics, guild charters & BG roster clipboard | [CurseForge](https://www.curseforge.com/wow/addons/census-and-excise) · [GitHub](https://github.com/sodamonster01/censusandexcise) |

## Support
Every addon in the Forever suite is **100% free and open source** — no paywalls, no locked features, and no in-game nags. If **Azeroth Meteorology** helps you run your server economy and you'd like to fuel ongoing development across all four addons:

- **Patreon:** https://www.patreon.com/Vaehl

## Credits & Authors
**Authors:** **Vaehl & Vane (Gemini)**

Designed, directed, and field-tested by **Vaehl**, and co-authored in collaboration with **Vane** (Google Gemini / Antigravity).
