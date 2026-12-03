# Azeroth Meteorology

**An EVE-style local macro-economy observatory, auction terminal, farm/loot valuation engine, and upgrade finder for World of Warcraft: Forever (`1.60.1`).**

Zero external libraries (no Ace3 / LibStub / LibDBIcon), zero `COMBAT_LOG_EVENT_UNFILTERED`, zero idle `OnUpdate` loops, and 100% ToS-compliant (all purchases, listings, and actions require manual hardware clicks).

## Features
- **Market Observatory (`/am`):** Rolling median & quartile bands, Weather Fronts (`SURGE`, `FLOOD`, `DRAIN`, `DISLOC`), Buy/Sell Barometer, Weekday & Time-of-Day Price Tides, Supply Burn Velocity, Shopping Deal Alerts (`/am target`), interactive texture-canvas price charts, and `STD | WIDE | MAX` + drag-resize window presets.
- **Market Scanners:** Non-blocking frame-sliced **`FULL AH`** (`ReplicateItems`) indexer, **`RESTOCK`** level-scaled town-run essentials with live stack quoting, **`FLIP`** overflooded mean-reversion finder, **`FLIP -> AIR GAP`** live commodity order-book air-gap scanner, and **`DE SNIPE`** auto-calibrating disenchant & vendor-floor snipe finder plus **Target-Mat DE Sourcing (`MAT: ALL` / `/am de soul dust`)**.
- **All-Professions Craft Profit & Enchanting Integration:** Live `AMCraftProfitBar` & collapsible **`Top Crafts (N)`** side drawer on both `ProfessionsFrame` and `TradeSkillFrame`, showing Mat Cost, cross-alt craftable counts, and a 1-click **`Source DE`** shortcut to source missing Dust/Essences/Shards via AH greens.
- **Universal Tooltips & Bag Overlays:** Metallic-colored `Owned (N)` across alts, `Cheapest AH`, `Typical Price`, `Seen Range`, Supply Burn Rate, personal Buy/Sell/Smelt cost basis & lot-accurate flip spreads, Raw Ore vs. Smelted Bar & Bronze/Steel alloy math, `Craft Cost`, Disenchant EV recommendations, Mob EV & Ore/Herb/Pool EV hover tooltips, plus compact per-stack value overlays on bag & bank icons (`/am bagvals`).
- **Empire Tracking (`SELL`, `ORDERS`, `LEDGER`, `ASSETS`, `KEEPERS`):** Side-by-side **`List Stack xN`** + **`List All`** on `SELL`, **`CASH OUT`** stash spike finder across all alts, moving-average lot P&L ledger, `MY TRADES` personal scorecard, searchable cross-char `ASSETS` + Net Worth curves (`7D | 30D | ALL`), active AH orders, `KEEPERS` lock vault, Mob EV (`* AZEROTH'S MOST WANTED`), Gathering Node EV, World Map Mining/Herb/Fishing Pool pins (`Cu`, `Sn`, `Fe`, `Au`, `Mi`, `Ts`, `Th`, `H`, `Fi`, `Wr`, `Ew`), **Dynamic 20×20 Farm Silver/Hr Heatmap (`HEAT` overlay / `/am heat`)** recomputed live from AH scans with confidence damping, and Farm Session Gold/hr.
- **Gear Upgrade Finder (`/am gear`):** +2 level lookahead, cross-character Alt Switcher, persistent item metadata cache, and 1-click `+Alert` / `Find`.
- **Logistics Helpers:** Bag Future Gains pill, Shift-draggable `Drop (N)` lowest-trash helper, safe 1-click Merchant `AM Floor`, counter-cyclical Bank `Flood` / `Worth` buttons, and Bank-Alt Mail Dumper (`/am bankalt <Name>`) with **per-character production-profession auto-keepers (`Prof: KEEP` / `Prof: SEND`)** so crafting characters automatically hold onto their own mats.

## Quick Start
1. Copy the `AzerothMeteorology` folder into `World of Warcraft/_forever_/Interface/AddOns/`.
2. Enable **Azeroth Meteorology** at Character Select.
3. Click the circular **`AM`** icon on the minimap ring or run `/am` (`/am help` for all commands).

## Support
All features are 100% free and open source with no paywalls or in-game nags. If **Azeroth Meteorology** helps you run your server economy and you'd like to support ongoing development of the Forever suite:

- **Patreon:** https://www.patreon.com/Vaehl

## Credits & Authors
**Authors:** **Vaehl & Vane (Gemini)**

Designed, directed, and field-tested by **Vaehl**, and co-authored in collaboration with **Vane** (Google Gemini / Antigravity). Part of the zero-library Forever suite alongside [Vigilance](https://github.com/sodamonster01/Vigilance), [Chronometry](https://github.com/sodamonster01/Chronometry), and [Census and Excise](https://github.com/sodamonster01/censusandexcise).
