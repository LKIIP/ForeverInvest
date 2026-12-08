# ForeverInvest

A lightweight **World of Warcraft: Forever** add-on for tracking and graphing your Auction House investments using your existing **Auctionator** scans.

## What It Does
- **Stock-Style Profit Graphs:** Track your total wealth over time or click any item to view its market price against your break-even line, with timeframe filtering (`24h`, `7d`, `30d`, `All`).
- **Separate Lots & Averaged View:** Each purchase is tracked as its own lot with its own buy price. Multiple lots of the same item fold neatly under a dropdown so you can view either the combined average or individual lots.
- **AH-Close Buy Prompt:** Items you buy at the Auction House are buffered until you close the AH, then shown in a simple checklist (all unchecked by default) so normal buys don't clutter your portfolio.
- **Automatic Sales, Lost Fees & Undo:** Looting AH sale mail records partial or full sales with exact 5% AH cuts; expired or canceled return mail adds lost deposits to your cost basis. You can also record manual sales (with a Direct Trade option) and undo any sale from the **Sold** tab.
- **Item Tooltips:** Hovering a tracked item in your bags or at the Auction House shows your held quantity, average buy price, and break-even price (including the 5% AH cut).
- **Watchlist Tab:** Track market price graphs for items you haven't bought yet (`+ Watch`) without affecting your Portfolio Wealth or P&L, and convert them to active lots in one click.
- **Resizable Window:** Drag the bottom-right corner to resize the window—the stock graph scales smoothly in both width and height and remembers your size.
- **Easy Adding & Sorting:** Add items by **Alt-clicking** them, searching by name, or entering an Item ID. Sort your list by Name, Profit, ROI %, or Total Value.
- **Cross-Character & Guild Sync:** Shared across all characters on the same realm and faction, with one-click targeted AH scans and optional guild price syncing.
- **Draggable Minimap Button:** Works on both round and square minimaps (Leatrix Plus, ElvUI, etc.) and can be hidden in the Options cogwheel.

## Included Add-Ons
- **`ForeverInvest/`** — The main investment tracker.
- **`ForeverInvestSync/`** — Optional zero-UI companion add-on for guildmates who run Auctionator and want to share their scans with you on request.

## Installation
1. Download the repository (**Code → Download ZIP**) or grab the latest release.
2. Copy `ForeverInvest/` (and optionally `ForeverInvestSync/`) into:
   ```
   World of Warcraft\_forever_\Interface\AddOns\
   ```
3. Make sure **Auctionator** is enabled.

## Commands
- `/fi` or `/invest` — Open or close the ForeverInvest window.
- `/fi scan` — Scan all tracked items (Active + Watchlist) through Auctionator; automatically uses Full Scan when 18+ items are queued and Full Scan is ready.
- `/fi scan a` — Scan only your Active investments (AH must be open).
- `/fi scan w` — Scan only your Watchlist items (AH must be open).
- `/fi guildsync` — Pull newer prices for your tracked items from online guildmates.
- `/fisync` — Check or toggle the optional `ForeverInvestSync` companion add-on.
