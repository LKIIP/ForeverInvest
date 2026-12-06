### New Features
- **Dedicated Watchlist Tab:**
  - Track items you want to monitor without buying them or setting a purchase price using the new **`+ Watch`** button.
  - Watchlist items display pure market scan price graphs without affecting your Portfolio Wealth, Unrealized P&L, or Total ROI.
  - Fully included in targeted Auctionator scans (`/fi scan`) and Guild Sync.
  - Easily promote any watched item into your active portfolio with **`+ Move to Active`** (pre-filled with the latest scanned price) or remove it anytime.
- **Sold Tab — Cumulative Realized ROI % Graph:**
  - Viewing the **Sold** tab now displays a dedicated **Cumulative Realized ROI %** chart plotted against a `0%` baseline across **`24h`**, **`7d`**, **`1M`**, **`1Y`**, and **`All`** timeframes.
  - Automatically aggregates sales into scalable time buckets (`1h` on `24h`, `6h` on `7d`, and daily rollups on `1M`/`1Y`/`All`) to stay smooth and readable even with large trade histories.
  - Hovering over period buckets displays a **Top 3 Sellers** breakdown highlighting the biggest profit/loss drivers for that period.
- **Resizable Window & Compact 2x2 Sidebar:**
  - Drag the bottom-right resize handle (`740x460` up to `1300x860`) to resize the window — your preferred size is saved automatically and the chart scales dynamically in both width and height.
  - Reorganized the sidebar header into a cleaner 2x2 layout (`Active` / `Watch` on top, `Sold` / `Sort` below), with clicking `Active` also jumping straight back to the Total Portfolio overview.

### Graph Visual Optimizations
- **Calendar-Aligned Gridlines & X-Axis Labels:**
  - Vertical gridlines and date/time ticks now snap to real local calendar boundaries — exact hours on `24h`, local midnight (`00:00`) per day on `7d`, Mondays on `1M`, and the 1st of each month on `1Y`/`All`.
  - Added subtle, low-key horizontal and vertical gridlines for easier visual tracking across the full chart.
- **Distinct Period-Bucket Markers:**
  - Multi-sale period buckets on the Sold ROI graph now render as **gold-framed badges** to visually separate them from individual single-trade data points, with an updated dynamic legend.
- **Smarter Tooltip Positioning:**
  - Hover tooltips on the right side of the chart now anchor inward to prevent clipping near the window edge.
