# Azeroth Meteorology

**An EVE-style local macro-economy observatory, auction terminal, dynamic farm heatmap, loot valuation engine, and gear upgrade finder for World of Warcraft: Forever (`1.60.1`).**

Zero external libraries (no Ace3 / LibStub / LibDBIcon), zero `COMBAT_LOG_EVENT_UNFILTERED`, and zero idle `OnUpdate` loops.

**Links:** [CurseForge](https://www.curseforge.com/wow/addons/azeroth-meteorology) · [GitHub](https://github.com/sodamonster01/BetaSoul) · [Patreon](https://www.patreon.com/Vaehl)

## Features
- **Modular Breaker Panel (Top-Right Gear Icon / `/am breakers` / `Esc -> Options -> AddOns`):** Flip features ON (green) or OFF (grey) on the fly with detailed hover explanations, **`ALL ON`**, **`MINIMAL`**, **`DEFAULTS`**, and **`RESET POS`** presets, **Shared Alt Watchlist** toggle (shared vs. per-character watchlist), **Shift-Only Tooltips** (with live `Shift` refresh on items, mobs, and gathering nodes), and quiet login by default (opt-in **Login Chat Banner**).
- **Market Observatory (`/am`):** `24H | 48H | 7D | 14D | 30D | ALL` horizons (`7D` default with intraday `MM/DD HHh` timestamps), rolling median & quartile bands, spike-resistant Trimmed Gathering Basket Index, Weather Fronts (`SURGE`, `FLOOD`, `DRAIN`, `DISLOC`), Buy/Sell Barometer, Weekday & Time-of-Day Price Tides, Supply Burn Velocity, Shopping Deal Alerts (`/am target`) with chat pings, interactive texture-canvas price charts, and `STD | WIDE | MAX` + drag-resize window presets.
- **Market Scanners:** Non-blocking frame-sliced **`FULL AH`** (`ReplicateItems`) indexer, **`RESTOCK`** level-scaled town-run essentials with live stack quoting, **`FLIP`** overflooded mean-reversion finder, **`FLIP -> AIR GAP`** live commodity order-book air-gap scanner, and **`DE SNIPE`** auto-calibrating disenchant & vendor-floor snipe finder plus **Target-Mat DE Sourcing (`MAT: ALL` / `/am de soul dust`)**.
- **Dynamic 20×20 Farm Silver/Hr Heatmap (`HEAT` Overlay & `/am heat`):** Logs open-world kills & active farming pace into a 20×20 zone grid, recomputes live **silver/hr** dynamically whenever AH prices update (with confidence damping under 10 kills and AoE-safe loot timing), and paints translucent heat tiles below gathering pins on the World Map. Feeds live hotspots to **Chronometry** when installed.
- **All-Professions Craft Profit & Enchanting Integration:** Live `AMCraftProfitBar` & collapsible **`Top Crafts (N)`** side drawer on `ProfessionsFrame` and `TradeSkillFrame`, showing Mat Cost, cross-alt craftable counts, and a 1-click **`Source DE`** shortcut to source missing Dust/Essences/Shards via AH greens.
- **Universal Tooltips & Bag Overlays:** Metallic-colored `Owned (N)` across alts, `Cheapest AH`, `Typical Price`, `Seen Range`, Supply Burn Rate, personal Buy/Sell/Smelt cost basis & lot-accurate flip spreads, Raw Ore vs. Smelted Bar & Bronze/Steel alloy math, `Craft Cost`, Disenchant EV recommendations, Mob EV (`* AZEROTH'S MOST WANTED`), Ore/Herb/Fishing Pool EV hover tooltips, plus compact per-stack value overlays on bag & bank icons (`/am bagvals`).
- **Empire Tracking (`SELL`, `ORDERS`, `LEDGER`, `ASSETS`, `KEEPERS`):** Side-by-side **`List Stack xN`** + **`List All`** on `SELL`, **`CASH OUT`** stash spike finder across all alts, moving-average lot P&L ledger, `MY TRADES` personal scorecard, searchable cross-char `ASSETS` + Net Worth curves (`7D | 30D | ALL`), active AH orders, `KEEPERS` lock vault, World Map Mining/Herb/Fishing Pool pins (`Cu`, `Sn`, `Fe`, `Au`, `Mi`, `Ts`, `Th`, `H`, `Fi`, `Wr`, `Ew`), and Farm Session Gold/hr.
- **Gear Upgrade Finder (`/am gear`):** +2 level lookahead, cross-character Alt Switcher, persistent item metadata cache, and 1-click `+Alert` / `Find`.
- **Logistics Helpers:** Bag Future Gains pill, Shift-draggable `Drop (N)` lowest-trash helper, safe 1-click Merchant `AM Floor`, Bank `Flood` / `Worth` / `Fill Bags` buttons, and Bank-Alt Mail Dumper (`/am bankalt <Name>`) with **per-character production-profession auto-keepers (`Prof: KEEP` / `Prof: SEND`)** so crafting characters automatically hold onto their own mats.

## Quick Start
1. Install via [CurseForge](https://www.curseforge.com/wow/addons/azeroth-meteorology) or copy the `AzerothMeteorology` folder from [GitHub](https://github.com/sodamonster01/BetaSoul) into `World of Warcraft/_forever_/Interface/AddOns/`.
2. Enable **Azeroth Meteorology** at Character Select.
3. Click the circular **`AM`** icon on the minimap ring (or the AH title-bar dock button) or run `/am` (`/am help` for all commands).

To remove an outlier, first enable **Right-Click Delete Individual Data Point** in the Breaker Panel (OFF by default). Select its item in Market, right-click directly on the chart point, and confirm the item, time, and price. Only that item's history point is removed; the basket and chart statistics recalculate. The separate full-scan cache remains unchanged and may still supply current prices or other analytics. **ALL ON** enables this breaker; **DEFAULTS** and **MINIMAL** disable it.

The adjacent **Revert All** button works even when the breaker is OFF. After confirmation it restores deleted chart samples for every item in the current realm/faction market, not other markets. Outliers may return and history-based views recalculate. Already-present points are not duplicated; their saved recovery copies are retained. The usual history cap applies when future scans add data.

At the character bank, **Fill Bags** requests transfers of eligible bank items without requiring market history. Like Worth, it excludes keepers/ignored items, protected utility items, bound items and poor-quality items; locked stacks and stacks with incomplete item data are also skipped. The client decides what fits, including partial stacks and specialty bags. The chat message counts requests, not confirmed transfers; inspect the bank and bags and click again if needed.

The mailbox **Load AH Loot** button keeps items classified as potions in your bags. Items whose classification is unavailable are also skipped; an asterisk and tooltip identify the skipped count, and clicking reports it in chat. Try again after item data loads.

On **ORDERS**, sort saved order rows by **TOTAL LOW** or **TOTAL HIGH**, or return to **CHAR / NAME**. The total is the saved value for the whole row, not its per-unit price or guaranteed proceeds. Hover a row for its per-unit value and capture time. Buyout and bid values are identified on newly refreshed snapshots; older prices may be unclassified, unknown prices sort last, and other characters' saved orders may be stale. **QUERY ORDERS** refreshes only the current character.

On **Assets**, the **Pi** button beside search compares saved character wallets with estimated bag/bank holdings in separate pie charts. Characters normally use their class colors; `~` marks an adjusted color used to distinguish characters, so adjusted colors do not indicate class. Colors can repeat or look similar with many characters. Scroll each list for values and shares; `?` indicates an unknown class and `*` indicates missing item information or market price. Shares use known values only, so incomplete or stale snapshots can understate wealth. Bags and banks use the existing Assets valuation and exclusions (bound, poor-quality, ignored and protected utility items); AH orders are excluded. Existing character snapshots may contain an old default class if class detection failed. Tiny slices may not render at chart resolution, and exceptionally crowded pies are replaced by the full list.

In the popout, **WEALTH** switches to scrollable per-character bars, **LIQUIDITY** opens the Liquid vs. Non-Liquid observatory (a 3-way Empire Liquidity Mix pie & split bar comparing **Liquid Wallet Gold**, **Bags & Bank**, and **Active AH Orders** with combined Non-Liquid %, a daily `0%–100%` stacked Liquidity Ratio Trend chart synced to the `7D | 30D | ALL` window, and per-character liquidity ratio bars), and **PIES** returns to the character pie charts. On **WEALTH**, wallet and bag/bank estimates are stacked while saved auction estimates are shown separately (stale auction and inventory snapshots may overlap, and listings may have sold or expired). `AH saved` is not a live value; `?` indicates missing data, including an empty auction snapshot whose time is not stored. Hover any row or chart day for details. The popout is draggable and closes with `Esc`.

For temporary suffix diagnostics, run `/am suffixprobe on [itemID]`, then use ordinary AH item/browse searches or AM's Full AH scan. `/am suffixprobe report` opens a selected, copyable report; `/am suffixprobe off` stops capture and keeps the report, and `/am suffixprobe reset` clears it. Starting `on` again also clears previous observations. Reloading clears everything and turns the probe off. It issues no queries and does not change prices or saved data. Reports contain at most 60 observations, inspect at most 50 loaded rows per search update, may include repeated or incomplete results, and show coverage and missing fields. Item links are represented by their unmodified numeric `item:` payload only, without display text or seller names; missing links do not establish that a suffix is absent. Full-scan links are read once as each row is processed, so they may not yet be loaded.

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
