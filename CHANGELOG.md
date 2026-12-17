# Changelog

## v1.6.0

### New Features
- **Added a Name search box** at the top of **Type Filters** so you can filter gear by one or more words in an item's name (such as *"Magic"* or *"Silk Owl"*). Press **Enter** to search right away, and click **Clear Filters** to reset it.
- **Added stat exclusion using `0` as a maximum:** Setting a stat filter's **Max** field to `0` (such as **Stamina** with **Max `0`**) now excludes any gear with that stat and shows only items that have none of it.

## v1.5.2

### Improvements
- **Improved live price accuracy during normal searches:** Multi-variant random-enchant gear with cached prices older than a minute now checks live Auction House prices automatically in the background (up to 35 unique items per search), updating prices, sorting, and sold-out listings without needing a manual **Refresh Prices** click.
- **Improved Max price filtering on cached gear:** Random-enchant items whose older cached price was above your **Max price** cap are now checked against live Auction House prices and appear automatically if a cheaper listing is available within budget.

### Bug Fixes
- **Fixed a bug where** background price updates could clear a green **Confirm Buy** button even when the exact same auction and price were still available.
- **Fixed a bug where** *"No matching gear found."* could flash briefly while background live price checks were still finishing.

## v1.5.1

### New Features
- **Added a Refresh Prices button** in the top bar so you can re-check live Auction House buyouts for your current search results right away without running a Full AH Scan.

### Bug Fixes
- **Fixed a bug where** cached random-enchant gear could stay stuck showing an older, cheaper price after that listing sold out – checking an item, hovering it, or clicking **Refresh Prices** now updates its cached price to the current live buyout and clears out sold-out variants automatically.
- **Fixed a bug where** items whose live buyout rose above your **Max price** cap during auto-resolution or price refresh could remain in the results list.

## v1.5.0

### New Features
- **Added a persistent Local Item Database:** Gear stats learned during your searches and after Full AH Scans (including Auctionator full scans) are now saved locally across `/reload` and game sessions. Repeat searches stay 100% live against the Auction House while skipping redundant tooltip reading on known items, and the database automatically resets if a game patch changes item data.
- **Added a fast 2-tier Pawn upgrade cache:** Pawn item data and upgrade scores are now cached per session (well beyond Pawn's built-in 300-item cache), removing duplicate Pawn checks. Buying and equipping a new upgrade – or editing your Pawn scales – refreshes your upgrade scores immediately on the next scan without re-reading item tooltips.
- **Added a Settings menu and `/fgs` slash command:** Open **Options -> AddOns -> Forever Gear Scanner** (or type `/fgs`) to toggle **Pawn integration** on or off live without reloading your UI (handy if you want the fastest pure stat searches while Pawn is installed). You can also run `/fgs cleardb` to clear the Local Item Database anytime.

### Improvements
- **Improved live listing accuracy:** Searches always query the live Auction House so unlisted gear never appears. Single-listing items now trust the live Auction House roll directly instead of older Full AH Scan snapshots, and fresh Full AH Scans (and Auctionator full scans) replace previous snapshots cleanly so sold-out variants are cleared out right away while a failed or timed-out scan keeps your previous snapshot intact.
- **Improved background learning after Full AH Scans:** After a Full AH Scan or Auctionator full scan finishes, unseen gear variants are quietly learned into your Local Item Database during idle frames (pausing automatically while you search or enter combat), and hovering **Full AH Scan** now shows how many gear variants are stored in your Local Item Database.
- **Improved scan status messages and button sizing:** **Pawn Upgrades Only** searches now display *"Checking Pawn upgrades..."* while evaluating results, and the **Full AH Scan** button automatically widens for longer non-English labels so text never clips.

### Bug Fixes
- **Fixed a bug where** searching for **Two-Hand** or **Thrown** weapons with Category set to **Any Equipment** returned no results.
- **Fixed a bug where** clicking **Buyout** on a resolved random-enchant item (such as *"of the Owl"*) could arm a different random-enchant variant if your exact variant had just sold out, or fail to match an identical copy posted by another seller or after leveling up.
- **Fixed a bug where** setting a **Max Armour**, **Max DPS**, or **Max Damage** cap under **Any Equipment** still showed items with zero armor or zero weapon damage.
- **Fixed a bug where** searching by weapon base stats (`DPS`, `Speed`, `Min Damage`, `Max Damage`) or searching for a stat on fixed-stat or hybrid gear could hide valid items whose name shared a random-enchant suffix (such as *"of Power"* or *"of the Bear"*).
- **Fixed a bug where** shrinking search results while scrolled down the list could leave the results pane looking blank until you scrolled back up.
- **Fixed a bug where** switching **Pawn Spec** live after a **Pawn Upgrades Only** search could miss upgrades for your other specs.
- **Fixed a bug where** selecting **Armor -> Cosmetic** with **Back**, **Shirt**, or **Tabard** dropped the Cosmetic filter, or **Weapon -> Miscellaneous** offered **Wands** in the Slot menu.
- **Fixed a bug where** closing the Auction House during combat while the list was expanded could leave the Auction House window tall instead of restoring its normal height once combat ended.
- **Fixed a bug where** elemental wand and weapon damage tooltips on non-English clients (such as German) were not always parsed, and large numbers with thousands separators (like `1,200` or `1.200`) could be misread in stat filters.

### Update Notes
- Restart World of Warcraft once after updating (instead of only using `/reload`) so the game registers the new Local Item Database and Settings storage. After restarting, running one **Full AH Scan** will begin populating your Local Item Database automatically.

## v1.4.0

### New Features
- **Added an Expand / Collapse button** in the top-right bar so you can stretch the Auction House list down toward the bottom of your screen to view more items at once, while keeping the bottom Auction House tabs visible. The window automatically returns to its normal size when you collapse it, switch tabs, or close the Auction House.
- **Added a 4-page Quick Guide (`?` button)** in the top-right bar with illustrated diagrams explaining gear filtering, Full AH Scans for random-enchant items, sort pills and Pawn upgrades, and safe 2-step buyouts.
- **Added a dedicated Wands option** directly inside the `Slot` menu so you can search specifically for Wands without Guns or Crossbows mixed in.

### Improvements
- **Changed the Full AH Scan button and progress display:** Renamed **Full Gear Scan** to **Full AH Scan**, moved it into the top-right header bar to free up filter sidebar space, and embedded a live progress bar right inside the button.
- **Changed the Search button label** from **Search AH** to **Search**.
- **Improved the top Sort bar:** Restyled sort buttons to match the card stat pills, automatically added clickable sort pills for every stat filter you search with, and made the sort bar expand vertically when extra stat pills wrap onto another row.
- **Improved Full AH Scan progress tracking:** Progress now advances smoothly across scanning and item-detail loading instead of freezing at 99% near the end.

### Bug Fixes
- **Fixed a bug where** the stat filter suggestion menu could stay open on screen after clicking Search, Clear Filters, removing a stat row, or switching Auction House tabs.

### Update Notes
- Restart World of Warcraft once after updating (instead of only using `/reload`) so the game loads the new Expand icon and Quick Guide illustrations.

## v1.3.0

- **Added a Full Gear Scan button** so you can snapshot all Auction House equipment once and get instant stat filtering and Pawn upgrade scores on random-enchant gear (such as *"of the Owl"* or *"of the Tiger"*).
- **Added automatic Auctionator support:** If you run a Full Scan in Auctionator, Forever Gear Scanner automatically reuses those results so you do not need to scan twice.
- **Added live progress percentages** during Full Gear Scans so you can see how far along the scan is.
- **Improved Search AH speed:** Multi-page searches now load the next page while your current results are being read, and **Pawn Upgrades Only** searches skip grey junk and non-upgrade items much faster.
- **Improved random-enchant matching:** Gear with random stats now resolves cleanly during searches and hover without needing extra clicks, and Buyout matches the exact variant you clicked instead of picking a different random enchant.
- **Fixed a bug where** some random-enchant items showed empty brackets `[]` instead of their full item name.
- **Fixed a bug where** Full Gear Scan could get stuck repeating near the start while the gear count kept climbing forever.
- **Fixed a bug where** hovering or clicking Buyout during heavy Auction House throttling could freeze stat loading until you closed the Auction House.
- **Fixed a bug where** clicking Confirm Buy could say `"Purchased!"` even when the purchase failed (for example, not enough gold or the item was already sold).
- **Fixed a bug where** clicking Buyout on an item with only bid auctions left could overwrite the card with the wrong listing's stats.
- **Fixed a bug where** multi-page searches with strict filters could loop back to page 1 when the Auction House throttled page 2.
- **Fixed a bug where** a stale cached price could hide a cheaper live listing when using a Max Price filter.

## v1.2.3

- **Random-enchant stat resolution on hover & live tooltip/card refresh:** Items whose browse `ItemKey` hides rolled stats behind `<Random enchantment>` (or statless Uncommon+ gear) now display a `Stats on hover` pill instead of blank space, resolve the cheapest listing's concrete `itemLink` via a debounced `SendSearchQuery` on icon hover (and during `Buyout` inspect), and immediately update both the card's stat pills / Pawn upgrade score and the open `GameTooltip`.
- **Retrieving tooltip deferral & `requiredLevel` forwarding:** Deferred `RETRIEVING_ITEM_INFO` and 0-line tooltips to the async retry queue even when base `IsItemDataCachedByID` is already true, and forwarded `C_AuctionHouse.GetItemKeyRequiredLevel(itemKey)` to both `C_TooltipInfo.GetItemKey` and `GameTooltip:SetItemKey`.

## v1.2.2

- **Cascading Cat -> Sub -> Slot dropdowns:** Narrowed `Slot` choices dynamically to valid slots for the active `Cat` (`Weapon` / `Armor`) and `Sub` (e.g., `Plate` hides `Back` / `Neck` / `Shields`; `1H` weapons offer `Any` / `Main Hand` / `Off Hand`), auto-selected and locked `Slot` when a subcategory only has one slot (`Two-Handed Axes`, `Bows`, `Shields`, `Relic`), and cleared incompatible selections when changing category or subcategory.
- **Complete 1H Main Hand & Off Hand AH scans:** Selecting `Main Hand` (`INVTYPE_WEAPONMAINHAND`) or `Off Hand` (`INVTYPE_WEAPONOFFHAND`) on 1-handed weapons now also queries and matches generic `One-Hand` (`INVTYPE_WEAPON`) weapons so Off Hand / Main Hand searches include shared 1H axes, maces, swords, and daggers instead of returning `0` results.
- **Shield vs. Off Hand slot deduplication & contextual filters:** Disambiguated Blizzard's shared `"Off Hand"` label for `INVTYPE_SHIELD` using the localized `Shields` armor subclass name across all client languages, hid `Weapon Filters` when `Armor` (or an armor-only slot) is selected, and hid `Armour Filters` under `Weapon`, `Armor -> Miscellaneous`, or zero-armor slots (`Neck`, `Finger`, `Trinket`, `Held in Off-Hand`, `Relic`, `Shirt`, `Tabard`).

## v1.2.1

- **More complete `One-Hand` & async AH scans:** Expanded the `One-Hand` (`INVTYPE_WEAPON`) slot filter to include `Main Hand` (`INVTYPE_WEAPONMAINHAND`) and `Off Hand` (`INVTYPE_WEAPONOFFHAND`) weapons so 1-handed caster/healing maces, daggers, and swords are no longer missed, and replaced single-frame retry with timed multi-pass `C_Item.IsItemDataCachedByID` retries so uncached items aren't silently dropped on fast scans.
- **Classic green `+Healing` / `+Spell Damage` across all 11 locales:** Added shorthand green-item aliases and dual `+Healing and +Damage` rules across `enUS`/`enGB`, `deDE`, `frFR`, `esES`/`esMX`, `ptBR`, `ruRU`, `koKR`, `zhCN`, and `zhTW` (plus expanded Italian `itIT` Classic `Equip:` coverage for hit, haste, dodge, parry, block, defense, and penetrations).
- **Filter parsing & UI layout polish:** Treated `Req Level`, `Max price`, `Damage`, and `Armour` inputs strictly as integers so comma-thousands like `"1,200"` parse as `1200` instead of `1.2`, clamped overflowing green effect pills with ellipses (`...`) + hover tooltips, localized the zero-baseline Pawn `Upgrade` badge (`BADGE_UPGRADE`), and widened the left filter panel (`276px`) and label offsets for longer Russian/European labels.
- **Cleanup:** Removed the unused `/fgs` / `/gearscanner` slash command and empty `ForeverGearScannerDB` boilerplate.

## v1.2.0

- **All 11 official WoW languages supported:** Automatically adapts UI labels, dropdowns, sort bar, card tags, stat autocomplete, and number formatting to your `GetLocale()` client language (`enUS`/`enGB`, `deDE`, `frFR`, `esES`, `esMX`, `ptBR`, `itIT`, `ruRU`, `koKR`, `zhCN`, `zhTW`). Combines Blizzard GlobalStrings (`INVTYPE_*`, `ITEM_QUALITY*_DESC`, `ITEM_MOD_*`, `ITEM_LEVEL`, `ITEM_MIN_LEVEL`, `ARMOR_TEMPLATE`, `DAMAGE_TEMPLATE`, `SPEED`, `ITEM_SET_BONUS*`) with localized Classic/Forever `Equip:` stat parsing, including WoW Forever `ruRU` overrides, French non-breaking spaces (`\194\160`), comma decimals, and Korean/Chinese suffix stats.
- **AH tab `SetPoint` fix (without `LibAHTab`):** Fixed `Action[SetPoint] failed because[Cannot anchor to itself]` in `AttachToAuctionHouse()` when Auctionator/TSM (`LibAHTab-1-0`) is not installed by capturing the previous tab before `CreateFrame` appends the new tab to `AuctionHouseFrame.Tabs` and giving the tab an addon-prefixed frame name (`FGS_AuctionHouseTab`).

## v1.1.1

- **Tooltip set-bonus & proc fix:** Ignored `(N) Set:` and active `Set:` lines during item parsing so set bonuses (e.g. *Bindings of Elements* `(3) Set:` / `(6) Set:`) are no longer added onto an individual item's stats or pills. Excluded `Use:` and temporary proc descriptions from passive stat totals while keeping passive Classic `%` (`Crit`, `Hit`, `Dodge`, `Parry`, `Block`) stats intact.

## v1.1.0

- **Sort bar & result summary:** Added a top Sort bar (`Price`, `Pawn %`, `Name`) with live sort direction and result count, plus clear empty-state prompts before scanning or when no matches are found.
- **Cleaner filter panel & placeholders:** Auto-collapsed `Weapon Filters` and `Armour Filters` under `Any Equipment` (auto-expanding when selecting `Weapon` or `Armor`), widened dropdowns to avoid truncation on `Held in Off-Hand` and `Two-Handed Axes`, and added `Stat...`, `Min`, and `Max` input placeholders.
- **Card & dropdown polish:** Sized card right-column clearance dynamically so `Req Lvl` and red lock warnings never clip early, gave cards extra vertical breathing room, and inset the 40-stat autocomplete scrollbar so rows never clip.
- **Filtering & buyout fixes:** Cleared hidden `Speed` inputs when switching to `Armor`, added `INVTYPE_RANGEDRIGHT` (Guns/Crossbows/Wands) support to `Slot = Ranged`, enforced `Req Level` min against level-0 items, matched `itemLevel` and `itemSuffix` on 2-step buyouts, cleared pending buy state on `AUCTION_HOUSE_CLOSED`, broadened combined spell power tooltip rules, and re-filtered cached results live when switching Pawn `Spec`.

## v1.0.0

- **WoW: Forever architecture (`Interface: 16001`):** Rebuilt Auction House scanning on `C_AuctionHouse` browse queries, `C_TooltipInfo` / tooltip scanning, and `AUCTION_HOUSE_THROTTLED_SYSTEM_READY` backoff handling.
- **Equipable-only AH scoping:** Searches target `Weapon` and `Armor` classes only - no Trade Goods, Containers, or Consumables cluttering results.
- **Dedicated Held in Off-Hand slot:** Added a first-class `Held in Off-Hand` slot filter mapped directly to `Armor / Generic / INVTYPE_HOLDABLE`.
- **Forever stat parsing:** Extracts base stats plus Classic/Forever `Equip:` wording (combined Spell Power, split Healing + Spell Damage, school-specific spell damage, MP5/HP5, Crit, Hit, Haste, Expertise, Penetration, Defense, Block Value, Resistances).
- **Searchable stat dropdown:** Clicking an empty stat filter box now opens a scrollable list of all 40 supported stats without aliases or duplicate entries.
- **Clickable & filterable weapon pills:** Weapon cards render separate `Min Dmg`, `Max Dmg`, `DPS`, and `Speed` pills alongside stat pills (left-click to sort, right-click any pill to add a Stat Filter), plus a new `Speed` min-max filter in Weapon Filters.
- **Native Max price filter:** Replaced min/max price with a single `Max price` row using numeric Gold, Silver, and Copper inputs.
- **Unusable gear indicators:** Items you cannot equip tint soft red on the icon and highlight the failing requirement (proficiency, level, or class lock) directly on the card.
- **Optional Pawn integration:** Adds green `%` upgrade badges per card, resolved item comparison links in tooltips, a `Spec` filter/sort selector (`Any (Best)` or a specific scale), and hides cleanly if Pawn is not installed.
- **Hardware-safe 2-step buyout:** First click queries live auction pricing and switches the button to `Confirm Buy`; second click runs `PlaceBid` directly inside your click event.
