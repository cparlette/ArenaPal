# ArenaPal

Native macOS match statistics dashboard, deck inspector, and local opponent tracker for **Magic: The Gathering Arena**.

## Features

- **Stats Dashboard**: Overview KPIs (overall win rate, On the Play vs On the Draw win rates, format breakdown, streaks), searchable Match History inspector, Decks table with Commander, card images & rules text, and Opponent database.
- **Local SQLite Database (`~/Library/Application Support/ArenaPal/arenapal.sqlite`)**: Stores matches, decks, opponents, scouting notes/tags, and cached card metadata.
- **MTGA Card Database + Scryfall Fallback**: Automatically discovers and reads MTGA's `Raw_CardDatabase_*.mtga` SQLite database and enriches missing card images and oracle rules text via Scryfall's `/cards/arena/{grpId}` endpoint.

## Prerequisite in MTG Arena

To record live matches, enable detailed logging inside MTG Arena:

1. Open **MTG Arena** → **Options** → **Account**
2. Check **Detailed Logs (Plugin Support)**
3. Restart MTG Arena if prompted

MTGA writes logs to `~/Library/Logs/Wizards Of The Coast/MTGA/Player.log`.

## Build & Run

```bash
# Run unit tests
swift test

# Run directly via SwiftPM
swift run ArenaPal

# Or build a standalone ArenaPal.app bundle
chmod +x scripts/build_app.sh
./scripts/build_app.sh
open build/ArenaPal.app
```
