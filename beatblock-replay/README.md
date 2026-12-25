# Beatblock Replay

Allows you to record runs, play them back, and export them as video.\
This mod is still work in progress, and may not work outside Windows!

Heavily inspired by [bxt-rs](https://github.com/YaLTeR/bxt-rs/)

## Install

Download the mod and unzip it inside the Mods folder.

Video exporting requires you to have ffmpeg installed.
To install ffmpeg:
- Download the [binary](https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-full.7z)
- Unzip it anywhere
- Search "Environment Variables" in search bar and open it
- Click "Environment Variables"
- Click "Path" and "edit"
- Click "New" and paste the full path of ffmpeg in (e.g. `C:\Users\eren\Desktop\ffmpeg-9.0.1-full_build\bin`)
- Open a new terminal window and type `ffmpeg`, make sure you don't get an unknown command error
- Restart Steam, not just the game. The video export feature should be available now

## Usage

Play a level and hit the "Save Replay" button in the results screen.\
You can then watch it back in the Replays menu in the main menu and export it.

## Export Options

### Resolution
**Native**: exact multiples of the game's 600x360 resolution, so the video fills the frame with no bars\
**Bars**: standard 16:9 resolutions. The game keeps its aspect ratio and black bars fill the sides.\
**Tiktok / Reels**: 1080x1920 vertical. Crops the game to a centered square and adds black bars above and below\
**Custom**: lets you enter a width and height

You can use resolutions bigger than your monitor.

### FPS
**Render FPS**: At what FPS the export runs. Setting it higher than target FPS creates motion blur. Makes exports take way longer. `60` is recommended.\
**Target FPS**: The output video's FPS. `60` is recommended.

### Results Card
A temporary setting that freezes the last frame of the replay and shows the stats on the screen. This will be removed in the future.

### Audio
**Hit sounds**: Includes built-in game sounds (hits, holds, mines)\
**Chart sounds**: Includes custom sound effects defined by the level in the exported audio (the song is always included).\
**Audio bitrate**: AAC bitrate for the exported audio, `320` is recommended.

### Encoding
**Encoder**: Only H.264 encoders that ffmpeg can initialize on your PC are supported.\
`libx264` is CPU encoding

the others use a supported GPU (`h264_nvenc`, `h264_vulkan`, `h264_qsv`, `h264_amf`, `h264_vaapi`, `h264_videotoolbox`)\
Encoders that aren't supported by your GPU aren't listed.\
GPU options are experimental, but there are no known issues with them.

**Rate control**:
- **quality**: Prioritizes quality over file size, not recommended.
- **quality + cap**: Prioritizes quality with a bitrate cap, to keep file size under control. Recommended.
- **bitrate**: Targets the selected bitrate.

**Quality**: `14` to `28` for the quality modes. Lower values mean better quality and bigger files. Hidden when rate control is set to `bitrate`. Recommended: `18-24`\
**Bitrate**: `5` to `100` Mbps. Shown for `quality + cap` and `bitrate`.\
**Estimated size**: A rough video size estimate from the bitrate and replay length, including the results card.

### HUD
**Cursor**: Toggles the recorded mouse cursor overlay in the exported video.\
**Cursor size**: Sets the cursor overlay size to `1x`, `2x`, or `3x`. Recommended: `1x`
