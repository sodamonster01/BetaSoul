# Azeroth Meteorology — HANDOFF (v1.6.0)

**Target Client:** World of Warcraft: Forever (`1.60.1`, `## Interface: 16001`)  
**Live Workspace Path:** `World of Warcraft/_forever_/Interface/AddOns/AzerothMeteorology/`  
**SavedVariables:** `AzerothMeteorologyDB` (account-wide, region/realm/faction keyed)  
**Footprint:** 11 hand-built Lua modules (9,756 lines) + `Bindings.xml`, zero external libraries (no Ace3 / LibStub / LibDBIcon). Zero Lua runtime errors across live field testing.

---

## Collaborator & Design Ethos (Read First)
- **User:** Vaehl (experienced AI collaborator; runs **Vigil**, a Level 34+ Shockadin Paladin with **Skinning + Mining**, and bank alt **Nymira**).
- **Working Style:** Exhaustive honesty, direct pushback encouraged, zero flattery/hype, receipts over guesses, pull-only UI, explicit uncertainty calibration (`Calibrating (N/10)` rather than pretending thin data is truth).
- **Important:** Never add automated buying/sniping without manual hardware clicks (ToS violation), never add background full-AH loops on UI refresh (tanks FPS), and keep `HANDOFF.md` updated after major milestones.

---

## Architecture (11 Lua Modules)

1. **`Core.lua`** (918 lines) — DB initialization (`AzerothMeteorologyDB`: `itemCache`, `watchlist`, `history`, `realmLatest`, `realmStats`, `macroPulses`, `ledger`, `assets`, `ownedOrders`, `mobLoot`, `nodeLoot`, `farmSessions`, `purchaseBasis`, `wallets`, `wealthHistory`, `characters`), `FormatGold` & `FormatGoldColored`, `ParseGoldInput` & `SetWatchTarget` (shopping deal alerts), bag enumeration, one-click listing (`PostBagItem`), AH search trigger (`SearchAHItem`), Sell/Keeper lock toggle (`ToggleIgnoreSell`), depth-preserving snapshot coalescing, bait-safe basket index base, native Keybinding handlers, and `/am` slash commands (`/am`, `/am gear`, `/am keep [item]`, `/am target <link/ID> <price|clear>`, `/am farm`, `/am bankalt <Name>`, `/am minimap`, `/am tooltips`, `/am scan`, `/am add`, `/am remove`).
2. **`Stats.lua`** (841 lines) — Quantile/band analysis (`Analyze`) with plain-English receipts, **Sell Barometer**, **Informed Buyer Advice** + Bargain Target (P25), weekday + **Time-of-Day Price Tides** (`Night`/`Morn`/`Aftn`/`Prime`), rolling realm median (`GetRollingMedian`), unified item summary (`GetItemMarketSummary`), **Actionable Weather** (`GetActionableWeather`: cross-char held spikes `>= +15%` + custom target-price `dealAlerts` + watchlist dips `<= -15%`), Sell guardrails (`EvaluateSell`), Ledger aggregation, and Analytics Weather Fronts (`SURGE` / `DRAIN` / `FLOOD` + `MOVERS`).
3. **`MobLoot.lua`** (626 lines) — Empirical **Mob Loot EV** (including **Skinning** leather/hide attribution via `itemID`-tagged slot dedupe + `skinDrops` extraction for `classID==7, subClassID==6`), **Gathering Node EV** (Mining veins & Herbs via `GameObject` GUID + `UNIT_SPELLCAST_SENT` + `EvaluateNodeByName`), and **Farm Session Gold/Hour** tracker (`StartSession` / `StopSession` / `farmSessions`). Protected by a `lootWindowCaptured` lock (reset on `LOOT_CLOSED`) so `LOOT_READY` + `LOOT_OPENED` never double-count a tap.
4. **`CraftProfit.lua`** (339 lines) — **Raw Ore vs. Smelted Bar** comparison (`Copper`, `Tin`, `Silver`, `Iron`, `Gold`, `Mithril`, `Truesilver`, `Thorium`), **Bronze & Steel Alloy Arbitrage** (`1 Copper + 1 Tin -> 2 Bronze`, `1 Iron + 1 Coal (5s cap) -> 1 Steel`) in item tooltips, plus live **Profession / Smelting Window Craft-Profit Bar** via `C_TradeSkillUI`.
5. **`Tooltips.lua`** (368 lines) — Metallic-colored universal **Item tooltips** (AH floor, supply, typical price, target deal-alert status, fronts, permanent `You Paid:` cost basis + gain/regret delta, Raw vs. Smelted `SMELT`/`SELL RAW`, Bronze & Steel `ALLOY`/`SKIP`/`BUY BAR`), out-of-combat **Mob tooltips** (`Calibrating (N/10)` -> `~EV/kill`, coin min–max, top drops, dedicated amber `Skins:` drop percentages), and out-of-combat **Ore Vein / Herb world-object tooltips** (`~EV/vein` + top drops). All `GetItem`/`GetUnit` reads guarded with `pcall`, `issecretvalue()`, and `InCombatLockdown()`.
6. **`Gear.lua`** (630 lines) — On-demand equipped gear lag audit (`C_Item.GetCurrentItemLevel`, split **Main Hand 1H** vs. **Two-Hand**), class/level armor & weapon proficiency, **+2 level lookahead** (`playerLevel + 2`, unlocking Level 40 Plate previews at 38–39) split into `nowItems` and `soonItems`, persistent `AM.db.itemCache` fallback (`n`/`q`/`il`/`rl`/`ic`/`el`/`cl`/`sc`/`s`), `GetItemStats` + cached out-of-combat hidden tooltip stat-scan fallback (`STR`/`AGI`/`INT`/`SPI`/`STA`/`AP`/`SP`, `Proc / Special` label for blue/epic proc gear), quality (`BLUE+`/`GREEN+`), budget cap, value/price/iLvl sorting, and out-of-combat persistent character paperdoll snapshot (`Gear.SnapshotCharacter` → `AM.region.characters[charName]`).
7. **`Scanner.lua`** (666 lines) — Watchlist commodity/item scanner with Browse fallback + non-blocking frame-sliced `FULL AH` (`ReplicateItems`, 15m server CD) indexer recording `min`, `secondMin`, `qty`, `listings`, cached `name`, 24-sample rolling `realmStats` (price + timestamp + qty), and true quantity-weighted order-book depth (`p25`/`med`/`p75`/`top5Qty`) for watchlisted items.
8. **`Ledger.lua`** (691 lines) — Account-wide mailbox invoice logger (`SALE`/`BUY`, AH cut, deposit) with `TakeInboxMoney`/`TakeInboxItem`/`AutoLootMailItem` hooks, header fallback for unread/"Open All" mail, exact commodity buy tracking via `ConfirmCommoditiesPurchase` + wallet delta + attachment summing, permanent `purchaseBasis` (`You Paid:`), moving-average open-lot **Realized Flip Profit** (`[FLIP +Xg (+%)]` / `[FLIP xN ...]`), **Boomerang Expiry Tracker** (`[EXP xN]`), cross-character wallet & daily **Net-Worth** snapshots (honest liquidation value: net 5% AH vs. vendor floor, open orders capped at `min(ask, marketMin) * 0.95`), assets (excluding locked Keepers, grays, & tools/rations), and active orders.
9. **`Logistics.lua`** (1,002 lines) —
   - **Bag Future Gains** pill docked beside bag gold (excluding locked Keepers & tools/rations); combat-deferred via `PLAYER_REGEN_ENABLED` to prevent combat `BackdropTemplate` taint.
   - Shift-draggable **`Drop (N)`** button anchored left of `BagItemSearchBox` (deletes 1 lowest-value gray or confirmed vendor-floor white/stackable per click; never deletes uncommon+ equipment).
   - Safe Merchant **`AM Floor (N)`** button (sells 1 confirmed vendor-floor item per click; skips random-suffix uncommon+ gear).
   - Counter-cyclical Bank warehousing: **`Flood (N)`** (`<= -20%` vs. median, Bags -> Bank) & **`Worth (N)`** (`> 0%` vs. median, Bank -> Bags) with post-settle moved-count receipts.
   - Bank-Alt **Mail Dumper** on `SendMailFrame` (`Set` + `Load AH Loot`).
   - **Protected utility exclusion list (`IsProtectedUtilityItem`)**: Mining Pick, Blacksmith Hammer, Skinning Knife, Arclight Spanner, Gyromatic Micro-Adjustor, Enchanting Rods, Hearthstone, Flint & Tinder, Food & Drink, Bandages, Fishing Poles, Quest items, and Keys.
10. **`Chart.lua`** (652 lines) — Pure-Lua texture canvas supporting 3 interactive modes with deduplicated date axes & hover crosshair telemetry: `SetData` (price regimes + normal-range bands), `SetCashflow` (daily Sales/Spent/Day Net/Cum Net), and `SetNetWorth` (daily Total Net Worth/Wallet/Assets/Orders).
11. **`UI.lua`** (3,023 lines) — 8-tab Trading Terminal (`MARKET` with top **Actionable Weather** strip including `DEAL HIT` radar, inline **+ Deal Alert** editor with 1-click `Use Bargain`, `BUY/SELL` lens, & plain-English hover-explained telemetry cards; `SELL` sorted green-above-median first; `GEAR` with `WEARABLE NOW` / `WEARABLE SOON` dividers + native `Shift`-compare hover tooltips; `ANALYTICS`; `LEDGER` with `AUCTIONS` | `MOB EV` | `FARM & NODES`; `ASSETS` with 4 Net-Worth KPIs + hoverable curve; `ORDERS`; `KEEPERS` two-column lock vault), Shift-draggable `AM` AH dock button, and orbiting minimap ring `AM` button.

---

## Critical WoW: Forever (`1.60.1`) Engine Invariants
- **NEVER register `COMBAT_LOG_EVENT_UNFILTERED`** — restricted on the 12.x/Forever engine and triggers Blizzard's UI action block popup.
- **Guard `issecretvalue()` + `InCombatLockdown()`** whenever reading unit/object tooltips, `UnitGUID`, `UnitName`, or spell targets.
- **No background full-AH scans on UI refresh** — keep `GEAR` strictly pull-only (manual `Refresh` / `New Data` button) and throttle `ITEM_CACHE_UPDATED` to 1.0s on name-dependent tabs only.
- **Sub-1s gear AH lockup guard** — `Core.PostBagItem` enforces a `>= 100` copper floor on non-commodity items.
- **Always validate Lua syntax before `/reload`** — check for unclosed single-line strings (never put raw newlines inside `"..."`), balanced `()` / `{}` / `[]`, and balanced Lua block keywords (`function`/`if`/`for`/`while`/`repeat` vs `end`/`until`).

---

## Version History (v1.0.0 -> v1.4.0)
- **v1.0.0:** Gathering Node EV (`GameObject` veins/herbs) + timed Farm Session Gold/Hour tracker (`LEDGER -> FARM & NODES`).
- **v1.0.1:** Fixed commodity `BUY` expense tracking (hooks `ConfirmCommoditiesPurchase` wallet delta + sums mail attachments).
- **v1.1.0:** `CraftProfit.lua` (Raw Ore vs. Smelted Bar tooltips + Profession Window profit bar), `MARKET` `BUY LENS` + P25 Target Buy, and Ore Vein / Herb world-object hover tooltips.
- **v1.1.1:** Permanent **`You Paid:`** cost basis + live gain/regret delta on item tooltips.
- **v1.2.0:** **Account Net-Worth Curve** + 4 KPIs in `ASSETS`, and **Realized Flip Profit** (`[FLIP +Xg (+%)]`) badges in `LEDGER`.
- **v1.2.1:** Protected profession tools, food/water, bandages, fishing poles, quest items, and keys from Mail Dumper & Merchant Floor.
- **v1.2.2–v1.2.3:** Shift-draggable **`Drop (N)`** lowest gray/vendor-floor button anchored left of `BagItemSearchBox`.
- **v1.3.0–v1.3.1:** Bank **`Flood (N)`** (`<= -20%` Bags -> Bank) & **`Worth (N)`** (`> 0%` Bank -> Bags) warehousing buttons.
- **v1.3.2:** Skinning attribution fix in `MobLoot.lua` (`itemID` in loot dedupe key so skinned leather/hides fold into beast `EV / kill`).
- **v1.3.3–v1.4.0:** `lootWindowCaptured` tap-dedupe lock + one-time pre-v1.3.4 `nodeLoot` migration; dedicated amber `Skins:` tooltip percentages; metallic gold/silver/copper formatting (`FormatGoldColored`); `KEEPERS` two-column lock vault + `/am keep [item]` (excluded from `ASSETS` & Bag Future Gains); `SELL` tab sorted green-above-median first; `GEAR` +2 level lookahead (`WEARABLE NOW` / `WEARABLE SOON` dividers) + native `Shift`-compare hover tooltips.
- **v1.4.1 (Data Integrity, Safety & Keybindings):**
  - `Bindings.xml` + `Core.lua`: Native WoW Keybindings UI entries (**Options → Keybindings → AddOns → Azeroth Meteorology**) for **Toggle Trading Terminal**, **Open Gear Upgrade Finder**, and **Start / Stop Farm Session** (with combat-safe open guard on UI toggles).
  - `Scanner.lua` + `Core.lua`: `FULL AH` now computes true quantity-weighted order-book depth (`p25`/`med`/`p75`/`top5Qty`) for watchlisted items instead of flattening to `min`, `RecordSnapshot` preserves rich depth during 15m coalescing, and `BuildMacroIndexHistory` guards scan-#1 bait outliers.
  - `Ledger.lua` + `UI.lua`: Added moving-average open-lot flip tracking (`openQty`/`openCost`, synced across `itemID` and `nameKey` aliases) + one-time chronological replay (`flipBasisV141`) so farmed sales stop getting falsely tagged `[FLIP]` while preserving permanent `You Paid:` tooltips; aligned `ASSETS` and `Net Worth` to honest liquidation value (net 5% AH vs. vendor floor, open orders capped at `min(ask, marketMin) * 0.95`); fixed `COLORS.selBg` nil typo on live farm session row and eliminated double `GetAggregatedAssets()` call.
  - `Logistics.lua`: Deferred `updateBagPills()` during `InCombatLockdown()` to `PLAYER_REGEN_ENABLED` (prevents combat `BackdropTemplate` taint on bag frames); blocked `Drop (N)` from deleting any uncommon+ equipment and `AM Floor` from vendoring random-suffix uncommon+ gear (`suffixID ~= 0`); post-settle moved-stack reporting on `Flood`/`Worth`/`Load AH Loot`; aligned `NUM_BANKBAGSLOTS or 6`.
  - `Tooltips.lua`: Added `pcall`, `issecretvalue()`, and `InCombatLockdown()` guards around `tooltip:GetItem()` and `tooltip:GetUnit()`.
  - `Gear.lua`: Added cached, out-of-combat hidden tooltip stat-scan fallback (`ClearLines()` + `SetHyperlink`, no `Show()`) when `C_Item.GetItemStats` / `GetItemStats` returns empty on WoW: Forever 1.60.1.
- **v1.5.0 (Actionable Weather, Alloys & Price Tides):**
  - `CraftProfit.lua` + `Tooltips.lua`: Added Bronze (`1 Copper + 1 Tin -> 2 Bronze`) and Steel (`1 Iron + 1 Coal`, vendor-capped at 5s) alloy profit comparisons directly onto Copper/Tin/Iron/Bronze/Steel tooltips.
  - `Stats.lua` + `UI.lua`: Added **Actionable Weather** strip across the top of `MARKET` cross-checking Vigil & Nymira's bags/bank for spiking stock (`>= +15%`, ranked by bonus gold above median) alongside watchlisted buy dips (`<= -15%`), with full breakdown tooltip and click-to-jump.
  - `Stats.lua` + `UI.lua`: Added calibrated **Time-of-Day Price Tides** (`Night` 00–05 / `Morn` 06–11 / `Aftn` 12–17 / `Prime` 18–23, gated on `>= 2` blocks with `>= 2` scans each) alongside weekday seasonality in the upgraded `TIMING & TIDES` card.
- **v1.5.1 (Instant Full-AH Chart Backfill):**
  - `Core.lua` + `Scanner.lua`: Added `Core.SeedHistoryFromRealmStats` so adding any item to the `MARKET` watchlist (and loading existing watchlisted items on `ADDON_LOADED`) immediately backfills up to 24 past `FULL AH` scans from `realmStats` + `macroPulses` instead of starting with only 1 seed point. `realmStats` now saves parallel timestamps (`ts`) and quantities (`q`) alongside prices (`p`) up to 24 samples per item.
- **v1.5.2 (GEAR Stability & Persistent Cache):**
  - `Core.lua` + `Gear.lua`: Added account-wide persistent `AM.db.itemCache` for static gear metadata (`name`, `quality`, `iLvl`, `reqLevel`, `icon`) populated on every `GetItemInfo` hit and `GET_ITEM_INFO_RECEIVED`, stopping WoW's client cache eviction from making gear upgrades randomly vanish and reappear. Raised cold-slot request batch from 60 to 100 and stopped `scanTooltipStats` from caching `false` when a tooltip had `< 2` lines.
  - `UI.lua`: Reset `GEAR` right-pane scroll offset on slot switch (and clamp on filter shrink) so short lists never render hidden off the top of the viewport; fixed `COLORS.selBg` nil typo on the selected left-rail slot; surfaced pending `N loading (click Refresh)` count directly in the slot banner even when partial results are shown.
- **v1.5.3 (Character Paperdoll Snapshot & Proc Labels):**
  - `Core.lua` + `Gear.lua`: Added `AM.region.characters[charName]` persistent out-of-combat paperdoll snapshot (`Gear.SnapshotCharacter`, updated on login, gear swap, and level-up with `InCombatLockdown()` + `issecretvalue()` guards) saving level, class, race, guild, avg iLvl, and all 17 equipped slots with live-link stats and `equipLoc` (so mobile knows when a 2H weapon occupies Off-Hand). Expanded `AM.db.itemCache` to include `equipLoc`/`classID`/`subClassID`/`statStr` so the Windows bridge can compute mobile upgrades without an external item DB. Labeled blue/epic 0-base-stat items as `Proc / Special` instead of `Random Stats`.
- **v1.6.0 (Interactive Cashflow/Net-Worth Charts, Plain-English Clarity & Shopping Deal Radar):**
  - `Chart.lua`: Added interactive hover crosshair tooltips + deduplicated X-axis date labels to `SetNetWorth` (Total/Wallet/Assets/Orders) and `SetCashflow` (Sales/Spent/Day Net/Cum Net), and fixed duplicate midpoint date labels on `SetData` (auto-switches to `HH:MM` when all scans fall on one day).
  - `Core.lua` + `Stats.lua` + `Tooltips.lua` + `UI.lua` + `wow_bridge.py`: Added Target-Price Shopping Deal Alerts (`Core.ParseGoldInput`, `Core.SetWatchTarget`, `/am target <link/ID> <price|clear>`, inline `+ Deal Alert` popup on `MARKET` with 1-click `Use Bargain`, gold `DEAL!` watchlist badges, `DEAL HIT (N)` top weather bar priority, item tooltip alert status, and `weather.dealAlerts` in `wow_bridge.py`).
  - `UI.lua` + `Stats.lua` + `Tooltips.lua` + `Chart.lua`: Plain-English clarity pass (`Typical Price`, `Price Swing`, `Market Depth`, `Best Time to Trade`, `Rank X/100`) with hover explanations on all 4 bottom `MARKET` telemetry cards.

---

## Roadmap (Vacation Sprint — Starting 2026-11-29)

### 1. Continuity & Backup
- [x] Configured local git `sodamonster01 <sodamonster@gmail.com>`, wired `origin` (`https://github.com/sodamonster01/BetaSoul.git`), and pushed `v1.5.3` baseline commit (`904d6b0`) + tag `v1.5.3`.

### 2. WoW Addon Polish (Field-Testable on Vigil & Nymira Now)
- [x] **Chart hover crosshairs + X-axis date labels** on `LEDGER` Cashflow & `ASSETS` Net Worth charts (and dedupe repeated midpoint date labels on `MARKET` chart). *(Shipped v1.6.0)*
- [x] **Plain-English UI polish pass:** keep the rigorous quantile/barometer math underneath while making surface labels and hover explanations friendlier for general players. *(Shipped v1.6.0)*
- [x] **Target-Price Shopping Deal Alerts** (`+ Deal Alert` popup, `/am target`, `DEAL HIT` radar in Actionable Weather & `wow_bridge.py`). *(Shipped v1.6.0)*
- [ ] **Small hygiene tweaks:** optional minimum-bonus copper floor on `CASH OUT` weather strip; in-UI row prune for stale Mob/Node/Farm Session entries; optional by-zone farming rollup.

### 3. AzMet Android Companion App (Pixel 10 Pro — Android CLI Installed)
- [x] **WoW Addon Character Paperdoll Snapshot (`Gear.lua` / `Core.lua`):** Save lightweight `AM.region.characters[charName]` (level, class, equipped slots: `itemID`, `name`, `quality`, `ilvl`, `reqLevel`, `statStr`) on login & `PLAYER_EQUIPMENT_CHANGED` (out-of-combat safe) so mobile can render a `C`-key paperdoll sheet.
- [x] **Unified Windows Tailscale Bridge (`wow_bridge.py`):** Watches `WTF/Account/.../SavedVariables/AzerothMeteorology.lua` (flushed on `/reload` & logout), emits compact `azmet.json` (including pre-matched upgrades per paperdoll slot), and serves over private Tailscale HTTP (`http://100.116.114.3:8742/azmet.json`, verified live from Pixel 10 Pro Chrome) — architected to add `/betasoul.json` later under the same bridge.
- [x] **Kotlin/Compose Companion App (`WaystoneApp`, `com.vaehl.waystone` v0.1.0):** 5-tab offline-cached obsidian/cyan/emerald/amber dashboard built & deployed to Pixel 10 Pro (10.58 MB debug APK, pure Kotlin + Compose + `org.json` + `HttpURLConnection`, cleartext restricted to Tailscale IP `100.116.114.3`):
  - `WEATHER`: Net Worth hero card + sparkline, Actionable Weather (`CASH OUT` spikes + `ON SALE` dips), Bronze/Steel alloy pulse, Realm Movers.
  - `MARKET`: Watchlist + Macro Basket Index with touch-draggable price chart & Timing/Tides readout.
  - `GEAR`: Interactive **Paperdoll (`C` character sheet)** with quality borders & lag badges (2H-aware Off-Hand); tap any slot to inspect equipped item + `WEARABLE NOW` / `WEARABLE SOON` AH upgrades.
  - `EMPIRE`: `LEDGER` (14d cashflow + flips) · `ASSETS` (searchable cross-char bags/bank) · `ORDERS`.
  - `FIELD`: `MOBS` (searchable EV/kill) · `NODES & FARM` (vein EV + session G/hr).

### 4. Deferred Until Live Field-Testing Alt Exists (Herbalism + Enchanting Druid/Priest)
- [ ] Verify WoW: Forever Disenchant skill-gate rules live, then add Disenchant EV vs. AH vs. Vendor tooltips.
- [ ] Live-test Herbalism node EV and expand `CraftProfit.lua` to Alchemy / Herbalism recipes.

