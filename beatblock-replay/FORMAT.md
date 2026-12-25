# `.bbr` replay file format

A `.bbr` file holds a small JSON header and a block of recorded frames. It records the
inputs, paddle angle, cursor position, and timing from a run. The chart and song stay in
the level: playback loads that level again and feeds the recorded inputs into it, so the
level must still be installed for the replay to work.

All numbers in the file are little-endian.

## File layout

| Offset | Size | Field | Description |
|---:|---:|---|---|
| 0 | 4 | Magic | The text `BBRP`, which marks the file as a replay. |
| 4 | 2 | Version | File format version. Currently `22`. |
| 6 | 4 | Header length (H) | Size of the JSON header in bytes. |
| 10 | 4 | Frame block length (B) | Size of the recorded frame data in bytes. |
| 14 | H | Header | JSON text, described below. |
| 14 + H | B | Frame block | Recorded frames, described below. |

The whole file is `14 + H + B` bytes.

## Frame block

The frame block holds `n = B / 18` frames, 18 bytes per frame. Values are grouped by
kind: all beats first, then all song times, then all wall times, then all angles, and so
on. To read frame `i` (counting from 0), take position `i` from each group.

| Group | Type | Starts at | Size each | Description |
|---|---|---|---:|---|
| Beat | 32-bit decimal | `0` | 4 bytes | Gameplay beat when the frame was captured, including fractions such as `128.5`. |
| Song time | 32-bit decimal | `4n` | 4 bytes | Position inside the song, in seconds. |
| Wall time | 32-bit decimal | `8n` | 4 bytes | Real time elapsed since the recording began, in seconds. Playback uses it to keep the original pacing. |
| Angle | 16-bit integer | `12n` | 2 bytes | Paddle angle in degrees × 100. For example, `9050` means `90.50°`. |
| Mouse X | 16-bit integer | `14n` | 2 bytes | Cursor X position in game pixels. |
| Mouse Y | 16-bit integer | `16n` | 2 bytes | Cursor Y position in game pixels. |

The game captures one frame per rendered frame. A run recorded at 60 fps uses about 65 KB
per minute; at 240 fps, about 260 KB.

## Header

The header is ordinary JSON. Its fields are:

| Field | Description |
|---|---|
| `fmt` | File format version. Matches the version field at offset 4. |
| `mod` | Version of the replay mod that recorded the file. |
| `level` | Path of the level folder, for example `Workshop/3045200/123456/` or `Custom Levels/MyLevel/`. |
| `variant` | Internal name of the level variant that was played. |
| `variantDisplay` | Name shown for the variant in menus. May be a language key. |
| `song` | Song title, taken from the level data. |
| `difficulty` | Numeric difficulty value of the variant. |
| `date` | Unix timestamp when the replay was saved. |
| `duration` | Length of the recorded gameplay in seconds. |
| `frames` | Number of frames in the frame block (`n`). |
| `startBeat` | Gameplay beat where the recording started. |
| `signature` | Fingerprint of the chart events when the replay was recorded. |
| `score` | Final score for the run. See below. |
| `taps` | List of input press/release events. See below. |
| `judges` | List of note judgements. See below. |
| `sounds` | List of short sounds that played during the run. See below. |

### `score`

| Field | Description |
|---|---|
| `hits` | Number of successful hits. |
| `misses` | Number of missed notes. |
| `barelies` | Number of barely-timed hits. |
| `maxCombo` | Longest streak of hits. |
| `maxHits` | Total number of notes in the chart that could be judged. |
| `pct` | Accuracy percentage. A barely-timed hit counts as a quarter of a miss. |

### `taps`

Each entry describes a change in the tap inputs:

| Field | Description |
|---|---|
| `beat` | Beat at which the input changed. |
| `p` | `1` if a tap button was pressed, otherwise `0`. |
| `r` | `1` if a tap button was released, otherwise `0`. |

### `judges`

Each entry describes one judgement:

| Field | Description |
|---|---|
| `kind` | `"hit"` or `"miss"`. |
| `beat` | Beat at which the judgement happened. |
| `hits` | How many notes the judgement covered. Chords and holds can count more than one. |
| `barely` | `1` if the hit was barely on time, otherwise `0`. |
| `mine` | `1` if this came from a mine, otherwise `0`. |

### `sounds`

Each entry describes a short sound that played during the run. The exporter loads the
song from the level, so the song is not listed here.

| Field | Description |
|---|---|
| `n` | Sound name. Built-in sounds use their normal name (for example `click` or `hold`); sounds supplied by the level are written as `level:<name>`. |
| `t` | Song time in seconds when the sound started. |
| `beat` | Gameplay beat when the sound started. |
| `v` | Volume multiplier. |
| `p` | Pitch multiplier. |
