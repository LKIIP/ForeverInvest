# ForeverInvest

A lightweight **World of Warcraft: Forever** add-on for tracking and graphing your personal Auction House investments using **Auctionator** scans.

## What It Does
- **Stock-Style Graphs & Timeframes:** View your total wealth (open holdings + realized cash) or individual item price history against your break-even line, filtered by `24h`, `7d`, `30d`, or `All`.
- **Separate Lots & Folded Dropdowns:** Every purchase is tracked as its own lot (manual price edits only affect that lot). Multiple lots of the same item fold under a dropdown so you can view the averaged graph or drill into individual lots.
- **AH-Close Buy Checklist:** Buys at the Auction House are buffered until you close the AH, then shown in an unchecked checklist so you only add actual investments.
- **Partial Sales, Lost Deposits & Undo:** Automatically logs AH sales from your mailbox, adds lost listing deposits when unsold auctions are returned, and supports manual sales (including Direct Trades with no 5% cut). View, remove, or **Undo** any sale in the **Sold** tab.
- **Bag & AH Tooltips:** Hovering any tracked item shows your held quantity, average buy price, and break-even price (including the 5% AH cut).
- **Dedicated Watchlist:** Add items with **`+ Watch`** to graph their scan prices without setting a buy price or affecting your Portfolio P&L, and move them to Active anytime.
- **Resizable Window:** Drag the bottom-right corner to resize—the graph scales dynamically and saves your preferred dimensions.
- **Quick Adding & Sorting:** Add items via **Alt-click**, item name search, or Item ID. Sort your portfolio by Name, Profit, ROI %, or Total Value.
- **Cross-Character & Guild Sync:** Shared across all characters on the same realm and faction. Use the **Sync** dropdown for local refreshes, targeted AH scans, or pulling newer prices from online guildmates.
- **Draggable Minimap Button:** Supports both round and square minimaps and can be toggled in the Options cogwheel.

## Requirements
- **Auctionator**

## Installation
Copy the `ForeverInvest` folder into:
```
World of Warcraft\_forever_\Interface\AddOns\ForeverInvest\
```

## Commands
- `/fi` or `/invest` — Open or close the window (or click the minimap button).
- `/fi scan` — Scan all tracked items (Active + Watchlist) via Auctionator; automatically uses Full Scan when 18+ items are queued and Full Scan is ready.
- `/fi scan a` — Scan only your Active investments (AH must be open).
- `/fi scan w` — Scan only your Watchlist items (AH must be open).
- `/fi guildsync` — Request newer prices for your tracked items from online guildmates.
