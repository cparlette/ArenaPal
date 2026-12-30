# ArenaPal

Native macOS match statistics dashboard, deck inspector, and local opponent tracker for **Magic: The Gathering Arena**.

## Features

- **Overview Dashboard & Daily Charts**:
  - KPI cards for overall win rate, On the Play vs On the Draw win rates, tracked opponents, current streak, and **longest win/loss streaks with the dates they occurred**.
  - Interactive **Matches per Day (Wins / Losses)** bar chart and **Daily Win Rate (%)** line chart with `7D` / `14D` / `30D` / `All` range filtering.
  - Hover tooltips showing each day's date, total games played, win/loss record, and win rate.
  - Clicking a bar on the **Matches per Day** chart jumps straight to the Matches tab filtered to that day.
  - Per-day breakdown table displaying total games played, win/loss record, win %, **On Play** and **On Draw** win % with match counts, and time played.
- **Matches History & Match Details**:
  - Distinguishes **Brawl** (`Play_Brawl_Historic`) from **Competitive Brawl** (`Brawl_Ladder`, ranked/challenge queues).
  - Brawl and Competitive Brawl rows display both decks' commanders and full **color identity** icons (including mana symbols in rules text, excluding reminder text).
  - Aborted/no-winner matches are kept and recorded as **Draw** instead of Incomplete.
  - Ignores `GameObjectType_Ability` log objects when tracking opponent seen cards so ability IDs don't collide with card `grpId`s.
  - Search by deck, opponent, commander, format, or notes, and filter by format, result (**Both / Wins / Losses**), or one or more dates via a **multi-day calendar picker** (days with recorded matches are marked with a dot).
  - Match inspector displays the match **Event ID**, seen opponent cards, and a **turn-by-turn event log** of what happened each turn.
- **Deck Inspector & Version History**:
  - Hides decks with no games played by default, with a **Show all decks** toggle (and hidden count) to view unplayed decks.
  - Deck stats including record, win %, On Play / On Draw win %, and per-deck **longest win/loss streaks with dates**.
  - **Compact, expandable card rows** showing quantity, name, and mana icons; clicking a row expands the card image, type line, and full rules text (loaded on demand via Scryfall).
  - Group the main deck by **All**, **Card Type**, or **Mana Value** (with Lands separated).
  - Automatic **deck version tracking** with added/removed card diffs; shows only the latest version by default with an expandable toggle for older history.
  - Clickable deck match history rows to inspect match details.
  - Fast loading and smooth scrolling via `LazyVStack` and lazy card/version resolution.
- **Opposing Commanders View**:
  - Dedicated **Commanders** tab grouping matches by opposing commander across all opponents (including partner pairs).
  - Shows aggregate win rate, On Play / On Draw records, longest win/loss streaks with dates, unique opponent count, commander card art/rules text, and full match history with dismissible detail popovers.
- **Opponent Tracker**:
  - Tracks opponent statistics and individual decks they play, named after their commander when available.
  - Filter to **repeat opponents** played more than once.
  - Clicking a match in an opponent's history opens match details in a **dismissible popover** (click outside or press Escape to close).
- **Colored Mana Icons**:
  - Renders mana costs and color identity pips as colored icons (sun, droplet, custom vector skull, flame, tree, diamond, snow, diagonal split hybrid symbols, and numeric generic mana).
- **Settings & Update Awareness**:
  - Shows the local SQLite database path and current file size.
  - **Built-in daily SQLite backups** saved to `~/Library/Application Support/ArenaPal/backups/` (keeping the last 14 daily snapshots), with **Back Up Now** and **Open Backups Folder** controls in Settings.
  - **Raw `Player.log` archive** appending original log bytes to daily files in `~/Library/Application Support/ArenaPal/logs/` (`Player-yyyy-MM-dd.log`) with rotation markers and deduplication, plus an **Open Logs Folder** button in Settings.
  - Detects when a newer `ArenaPal.app` build is available on disk and offers a one-click **Relaunch to Update** option.
- **Local SQLite Database (`~/Library/Application Support/ArenaPal/arenapal.sqlite`)**: Stores matches, turn events, decks, deck versions, opponents, opponent decks, scouting notes/tags, and cached card metadata.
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
