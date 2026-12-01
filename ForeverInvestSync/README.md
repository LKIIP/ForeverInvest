# ForeverInvestSync

An ultra-lightweight, zero-UI companion add-on for guildmates who run **Auctionator** and want to share their AH scan prices on request with players using **ForeverInvest**—without installing the full investment tracker.

## How It Works
- Listens silently on the invisible `FInvSync` addon channel (never prints anything in guild chat or whispers).
- Uses a single-responder handshake so only the guildmate with the newest scan sends prices.
- Automatically pauses during combat (`InCombatLockdown`) and yields if the full `ForeverInvest` add-on is also installed.
- Uses `/fisync` to check status, or `/fisync off` / `/fisync on` to toggle responding.

## Installation
Copy the `ForeverInvestSync` folder into:
```
World of Warcraft\_forever_\Interface\AddOns\ForeverInvestSync\
```
