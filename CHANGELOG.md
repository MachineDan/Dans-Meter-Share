# Changelog

## Unreleased

First release of **Dan's Meter Share**: a share button for WoW Forever's built-in damage meter.

### Features
- **Share button** in every damage meter window, styled like the meter's own buttons: post what the window shows to party, raid, instance, guild or say.
- **Whisper** someone you whispered recently, or type a name (with auto-complete).
- **How many:** top 3, 5, 10 or everyone, remembered between sessions.
- **Shift-click** shares again in the last channel.
- Click during combat and you're reminded when it ends (shift-click then posts it).
- `/dms` slash command for macros.

### Fixes
- Shares stopped after the title with `ADDON_ACTION_BLOCKED`: the game refuses chat an addon sends from a timer, so every line now goes out in the click.
