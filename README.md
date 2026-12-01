# Azeroth Meteorology

**An EVE-style local macro-economy observatory, auction terminal, farm/loot valuation engine, and upgrade finder for World of Warcraft: Forever (`1.60.1`).**

Zero external libraries (no Ace3 / LibStub / LibDBIcon), zero `COMBAT_LOG_EVENT_UNFILTERED`, zero idle `OnUpdate` loops, and 100% ToS-compliant (all purchases, listings, and actions require manual hardware clicks).

## Features
- **Market Observatory (`/am`):** Rolling median & quartile bands, Weather Fronts (`SURGE`, `FLOOD`, `DRAIN`, `DISLOC`), Buy/Sell Barometer, Weekday & Time-of-Day Price Tides, Supply Burn Velocity, Shopping Deal Alerts (`/am target`), interactive texture-canvas price charts, and `STD | WIDE | MAX` + drag-resize window presets.
- **Market Scanners:** Non-blocking frame-sliced **`FULL AH`** (`ReplicateItems`) indexer, **`RESTOCK`** level-scaled town-run essentials with live stack quoting, **`FLIP`** overflooded mean-reversion finder, **`FLIP -> AIR GAP`** live commodity order-book air-gap scanner (ignores historical median), and **`DE SNIPE`** auto-calibrating disenchant & vendor-floor snipe finder.
- **Universal Tooltips & Bag Overlays:** Metallic-colored `Cheapest AH`, `Typical Price`, `Seen Range`, Supply Burn Rate, personal Buy/Sell/Smelt cost basis & lot-accurate flip spreads, Raw Ore vs. Smelted Bar & Bronze/Steel alloy math, Disenchant EV recommendations, Mob EV & Ore/Herb Vein EV hover tooltips, plus compact per-stack value overlays right on bag & bank icons (`/am bagvals`).
- **Empire Tracking (`SELL`, `ORDERS`, `LEDGER`, `ASSETS`, `KEEPERS`):** Moving-average lot P&L ledger, `MY TRADES` personal scorecard (with Ore→Bar smelt cost linking), cross-character Net Worth & Asset curves (`7D | 30D | ALL`), active AH orders, `KEEPERS` lock vault, Mob EV (`* AZEROTH'S MOST WANTED`), Gathering Node EV, World Map Mining/Herb periodic-symbol node pins (`Cu`, `Sn`, `Fe`, `Au`, `Mi`, `Ts`, `Th`, `H`), and Farm Session Gold/hr.
- **Gear Upgrade Finder (`/am gear`):** +2 level lookahead, cross-character Alt Switcher, persistent item metadata cache, and 1-click `+Alert` / `Find`.
- **Logistics Helpers:** Bag Future Gains pill, Shift-draggable `Drop (N)` lowest-trash helper, safe 1-click Merchant `AM Floor`, counter-cyclical Bank `Flood` / `Worth` buttons, and Bank-Alt Mail Dumper (`/am bankalt <Name>`).

## Quick Start
1. Copy the `AzerothMeteorology` folder into `World of Warcraft/_forever_/Interface/AddOns/`.
2. Enable **Azeroth Meteorology** at Character Select.
3. Click **`AM`** on the minimap ring or run `/am` (`/am help` for all commands).

## Support
All features are 100% free and open source with no paywalls or in-game nags. If **Azeroth Meteorology** helps you run your server economy and you'd like to support ongoing development of the Forever suite:

- **Patreon:** https://www.patreon.com/Vaehl

## Credits & Authors
**Authors:** **Vaehl & Vane (Gemini)**

Designed, directed, and field-tested by **Vaehl**, and co-authored in collaboration with **Vane** (Google Gemini / Antigravity). Part of the zero-library Forever suite alongside [Vigilance](https://github.com/sodamonster01/Vigilance) and [Chronometry](https://github.com/sodamonster01/Chronometry).
