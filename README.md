# ASCC Macro

Automation tools for the Roblox game Anime Stars Card Collection. The current
module farms Anime Showdown and the repository is intended to contain other
game automation modules in the future.

## Current Features

- Automatic card loading with one strong card and two weak cards.
- Manual target-level runs with repeat support.
- Experimental Risk Auto mode based on the strong card's HP bar.
- Optional Health, Attack, Cash Profit, and Item Luck battle potions.
- Run logging and an analytics report generator.
- Configurable speed profiles.

## Requirements

- Windows with display scaling set to 100%.
- AutoHotkey v2.
- Roblox running in English.
- A display resolution of at least 1280 x 720.
- `Use Upgraded Walkspeed` disabled in the game settings.

## Usage

Run `ascc main.ahk`, configure the farming options and card positions, then
press **Start**. The macro standardizes the Roblox window to 1280 x 720.

Hotkeys:

- `Insert`: stop farming.
- `End`: close the macro completely.
- `F12`: toggle the macro state window.

`config.ini`, logs, and generated reports are local runtime data and are not
included in the repository.

## Credits

Originally based on [proterz/ascc-showdown](https://github.com/proterz/ascc-showdown).
