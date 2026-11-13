# Dan's Meter Share

Adds a share button to WoW Forever's built-in damage meter. Blizzard's meter stays exactly as it is;
you just get a share button in each meter window's header, left of the session dropdown and styled
like it.

## Features

- **Share in chat:** click the button and pick **Party**, **Raid**, **Instance**, **Guild** or **Say**.
  Channels you can't use right now are greyed out.
- **Whisper** without targeting anyone:
  - **Whisper target** sends it to your current target (the name is in the tooltip).
  - The **Whisper** submenu lists the last 5 people you whispered or who whispered you, plus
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
- **During combat** the game hides the meter's numbers from addons. Click anyway: the share is sent
  as soon as combat ends (Say can't be queued; click again after combat).
- Every extra meter window you open gets its own button.

## Commands

- `/dms party|raid|instance|guild|say [lines]`: share the main meter window (handy in a macro).
- `/dms whisper [name] [lines]`: whisper it to someone (no name = your target).
- `/dms lines 3|5|10|all`: set how many players to share.
