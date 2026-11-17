# Changelog

## Unreleased

First release of **Dan's Meter Share**: a share button for WoW Forever's built-in damage meter.

### Features
- **Share button** in every damage meter window, styled like the meter's own buttons: post what the window shows to party, raid, instance, guild or say.
- **Whisper** someone you whispered recently, or type a name (with auto-complete).
- **How many:** top 3, 5, 10 or everyone, remembered between sessions.
- **Shift-click** shares again in the last channel.
- Shares clicked during combat are sent when combat ends.
- `/dms` slash command for macros.

### Fixes
- Where the game only lets addons post to chat from a click (it blocked the second line with `ADDON_ACTION_BLOCKED`), the report now goes out in one go from the click instead of stopping after the title. Detected on restricted maps up front, and remembered until you change zone if the game blocks a line.
