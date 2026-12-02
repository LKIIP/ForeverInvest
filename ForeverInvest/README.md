# ForeverInvest

A lightweight **WoW Forever** add-on dedicated exclusively to tracking and graphing your investments using **Auctionator** full-scan price data.

## Features
- **Auctionator Integration & Targeted Scans:** Automatically reads prices via `Auctionator.API.v1` and records new graph points after scans. Click **Scan Tracked** (or run `/fi scan`) while at the Auction House to scan *only* your tracked investments via `MultiSearchExact`.
- **Stutter-Free Guild Sync:** Click **Guild Sync** (or run `/fi guildsync`) to pull newer Auctionator prices for your tracked items from online guildmates running either **ForeverInvest** or the zero-UI **ForeverInvestSync** companion add-on (single-responder handshake, combat-safe, paced chunking, debounced UI refresh).
- **AH-Close Purchase Checklist & Auto Listing Fees:** Buffers items you buy during an Auction House visit and pops up a checklist when you close the AH (all unchecked by default) so you only add actual investments to your portfolio—with their exact buy-time prices. Listing deposits are still automatically accumulated for already-tracked items.
- **Partial Sales, Realized P&L & Lost Deposit Tracking:** Auto-records AH sales from your mailbox (using exact 5% cut and refunded deposits) and adds lost listing fees automatically when unsold expired/canceled auctions are returned. Includes a manual **Sell** button (with a Direct Trade no-5%-cut option), proportional cost/fee splitting, a **Sold** history tab for closed trades, and a **Total Wealth (Open + Realized Cash)** portfolio graph.
- **True Net Profit (Fees & 5% AH Cut):** Subtracts lost listing fees—and optionally the standard 5% AH sale cut (toggleable in the top bar)—from individual and portfolio profits, plotting your true break-even line on the graph.
- **Manual Price & Fee Overrides:** Click any tracked item to edit its purchase price, quantity, or listing fee (e.g. `12g 50s` or `12.5`), or **Alt-click** an item in your bags, type an **item name** (with live autocomplete), or enter an **Item ID** in the bottom bar.
- **Cross-Character Attribution:** Account-wide `SavedVariables` (per realm & faction) showing which class-colored character added and last listed each investment, plus per-character quantity breakdown on hover.
- **Interactive Line Graph:** Displays your **Total Portfolio Value vs. Cost Basis** or any **Individual Item's Market Price vs. Purchase Price** with hover P&L tooltips.

## Installation
1. Copy the `ForeverInvest` folder into your WoW Forever AddOns directory:
   ```
   World of Warcraft\_forever_\Interface\AddOns\ForeverInvest\
   ```
2. Make sure **Auctionator** is installed and enabled.
3. In-game, open the graph with `/fi`, `/invest`, or the gold coin minimap button.
