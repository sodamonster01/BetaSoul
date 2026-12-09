# Azeroth Meteorology

**An EVE-style local macro-economy observatory, auction terminal, dynamic farm heatmap, loot valuation engine, and gear upgrade finder for World of Warcraft: Forever (`1.60.1`).**

Zero external libraries (no Ace3 / LibStub / LibDBIcon), zero `COMBAT_LOG_EVENT_UNFILTERED`, and zero idle `OnUpdate` loops.

**Links:** [CurseForge](https://www.curseforge.com/wow/addons/azeroth-meteorology) · [GitHub](https://github.com/sodamonster01/BetaSoul) · [Patreon](https://www.patreon.com/Vaehl)

## Features
- **Modular Breaker Panel & Cockpit Presets (`WORLD & UI` | `MODULAR TABS` — Gear Icon / `/am breakers` / `/am modular` / `Esc -> Options -> AddOns`):**
  - **1-Click Cockpit Presets (`/am preset lite|standard|advanced`):** Scale AM effortlessly between **`LITE`** (3 tabs: `MARKET · SELL · ORDERS` — a clean, razor-sharp Auction House addon), **`STANDARD`** (6 tabs: everyday goldmaker), and **`ADVANCED`** (all 8 tabs: full EVE Command Center), plus a one-time inline Welcome Preset Picker on brand-new installs (preview anytime via **`/am welcome`** or `PREVIEW WELCOME`).
  - **Individual Tab & World Breakers:** Hide any of the 8 main terminal tabs (passive tracking continues under the hood — zero data lost) or flip individual world overlays ON/OFF, with **`ALL ON`**, **`MINIMAL`**, **`DEFAULTS`**, **`RESET POS`**, **Shared Alt Watchlist**, **Shift-Only Tooltips**, opt-in **Compact Ticker HUD** (`/am hud`), and quiet login by default.
- **Market Observatory & Quant Charts (`/am`):**
  - **`PRICE | TIDES | DEPTH`** chart modes: interactive price curves with plain-English personal **`Avg Cost`**, **`Breakeven (+5%)`**, and **`[Buy]` / `[Sell]`** fill overlays; a **7×4 Weekday × Time-of-Day Price Tides Heatmap** (using outlier-resistant medians); and a live 10-tier **Order Book Depth & Wall Buyout Calculator** (click any tier to recalculate outlay, breakeven, and profit).
  - **Sector Basket Indices (`BASKET | ORE | HERBS | CLOTH | LEATHER | STASH`)** with macro AH auction volume histogram, `24H | 48H | 7D | 14D | 30D | ALL` horizons (with automatic all-time fallback when recent windows are empty), Weather Fronts (`SURGE`, `FLOOD`, `DRAIN`, `DISLOC`), Buy/Sell Barometer, Supply Burn Velocity, Shopping Deal Alerts (`/am target`), and `STD | WIDE | MAX` + drag-resize presets.
- **Active Trading Desk (`SELL -> FLIPS`, `SELL -> CRAFT`, `ORDERS` War Room):**
  - **`SELL -> FLIPS`:** Live open-lot flip book tracking unbound stock across bags, bank, mail, and active AH orders with avg cost, last recorded buy, breakeven (+5%), unrealized profit/ROI, and portfolio concentration — excluding soulbound/keepers.
  - **`SELL -> CRAFT`:** Account-wide Craft, Smelt, and **3:1 Enchanting Essence split/combine arbitrage** across all alts with Make-vs-Buy shopping lists and 1-click `Buy Mat` AH jumps.
  - **`ORDERS` Undercut War Room:** 1-click **`CHECK UNDERCUTS`** live status (`LIVE TOP`, `TIED`, `UNDERCUT` sorted by severity), quick cancel, and synced **`GROSS* (NET ~)`** header matching `ASSETS` net liquidation math.
- **Boomerangs & Deposits Lost (`LEDGER -> AUCTIONS` & `LEDGER -> BOOMERANGS`):** Captures exact auction deposits paid on post, tracks every expired or cancelled auction returned to your mailbox, deducts lost deposits from net profit, plots a daily **Flip Profit vs. Deposits Lost** chart with cumulative net & live **Deposit Drag %**, and ranks worst offenders by cost, return count, or recency.
- **Market Scanners:** Non-blocking frame-sliced **`FULL AH`** (`ReplicateItems`) indexer, **`RESTOCK`** level-scaled town-run essentials with live stack quoting, **`FLIP`** overflooded mean-reversion finder (with commodities-only **`FLIP GATHER`** filter), **`FLIP -> AIR GAP`** live commodity order-book scanner, and **`DE SNIPE`** auto-calibrating disenchant & vendor-floor snipe finder plus **Target-Mat DE Sourcing (`MAT: ALL` / `/am de soul dust`)**.
- **Farm Heatmap & Optimal Zone Loop Optimizer (`HEAT`, `LOOP`, `/am loop`):** Dynamic 20×20 open-world silver/hr heatmap plus a **Nearest-Neighbor + 2-opt circular gathering route optimizer** that draws shortest non-crossing farm circuits on the World Map (with optional read-only **Vigilance** PvP sighting badges) and ranks top loops under `LEDGER -> FARM & NODES`.
- **All-Professions Craft Profit & Enchanting Integration:** Live `AMCraftProfitBar` & collapsible **`Top Crafts (N)`** side drawer on `ProfessionsFrame` and `TradeSkillFrame`, showing Mat Cost, cross-alt craftable counts, and a 1-click **`Source DE`** shortcut.
- **Universal Tooltips & Bag Overlays:** Metallic-colored `Owned (N)` across alts (bags, bank, mailbox/in-transit, and AH), `Cheapest AH`, `Typical Price`, `Seen Range`, Supply Burn Rate, personal Avg Buy + **Last Recorded Buy** with live spread, Smelt/Alloy math, `Craft Cost`, Disenchant EV, Mob EV (`* AZEROTH'S MOST WANTED`), Ore/Herb/Fishing Pool EV, plus per-stack bag/bank value overlays (`/am bagvals`).
- **Empire Tracking & Logistics:** Side-by-side **`List Stack xN`** + **`List All`** on `SELL`, **`CASH OUT`** stash spike finder, `MY TRADES` scorecard, searchable cross-char `ASSETS` + Net Worth curves + **`Pi` Popout (`PIES | WEALTH | LIQUIDITY`)**, `KEEPERS` lock vault, Bank `Flood` / `Worth` / `Fill Bags`, Merchant `AM Floor`, and **Multi-Alt Mail Routing (`BANK | ORE | HERB | CLOTH | LW | ENCH` / `/am route`)** with in-transit asset tracking and per-character profession auto-keepers.
- **Gear Upgrade Finder (`/am gear`) & Public Bridge (`_G.AzerothMeteorologyBridge`):** +2 level lookahead, Alt Switcher, 1-click `+Alert` / `Find`, and a versioned read-only public bridge (`Bridge.lua`) powering sister-addon synergies (**Chronometry**, **FaunaPassport**, **Lineage**).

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
