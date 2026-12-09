<p align="center">
  <img src="media/dans-meter-share-logo.webp" alt="Dan's Meter Share logo" width="320">
</p>

# Dan's Meter Share

Share WoW Forever's built-in damage meter in chat: the top 3, 5, 10 or everyone, in two clicks.

Dan's Meter Share doesn't replace Blizzard's meter. The meter stays exactly as it is; you just get a share
button in each meter window's header, left of the session dropdown and styled like it.

## Features

- **Share in chat:** click the button and pick **Party**, **Raid**, **Instance**, **Guild** or **Say**.
  Channels you can't use right now are greyed out.
- **Whisper:** the submenu lists the last 5 people you whispered or who whispered you, plus
  **Type a name...**, which opens a box with the game's name auto-complete.
- **How many:** in the same menu, choose **Top 3**, **Top 5**, **Top 10** or **All** (up to 40 lines).
  Your choice is remembered.
- **Shares what the window shows:** damage, DPS, healing, interrupts, deaths and so on, for the
  current fight, the overall session or any past fight you picked in that window:

  ```
  Damage Done - Current Fight (1:42):
  1. Healy Dan 1.23M (12.1k/s, 34%)
  2. Tanky Bob 980.4k (9.6k/s, 27%)
  ```
- **Shift-click** shares again in the last channel you used.
- **Every meter window** you open gets its own button.

## Installation

1. Download **`DansMeterShare-x.y.z.zip`** from the [latest release](https://github.com/MachineDan/Dans-Meter-Share/releases/latest)
   (not the "Source code" downloads, and not **Code → Download ZIP**).
2. Open the zip and drag the **`DansMeterShare`** folder inside it into your AddOns folder, for example
   `World of Warcraft\_forever_\Interface\AddOns\`. You should end up with `AddOns\DansMeterShare\DansMeterShare.toc`.
3. Restart the game.

Or install it through the CurseForge app, which does all of this for you.

## Usage

Click the share button in a meter window's header and pick a channel. There's no options page: how many
players to share is picked in the same menu (**Top 5** by default).

### Slash commands

`/dms` and `/metershare` both work.

| Command | What it does |
| --- | --- |
| `/dms party`, `raid`, `instance`, `guild` or `say` `[lines]` | Share the main meter window (handy in a macro) |
| `/dms whisper <name> [lines]` | Whisper it to someone |
| `/dms lines 3`, `5`, `10` or `all` | Set how many players to share |

## Good to know

- **During combat the game hides the meter's numbers from addons.** Click during combat and you get
  a reminder when it ends: shift-click then to share in the same channel.
- **All** stops at 40 lines, so a full raid can't flood the chat.

## Compatibility

Made for the WoW Forever (**1.60**) client and its built-in damage meter. No libraries.

## License

[MIT](LICENSE)
