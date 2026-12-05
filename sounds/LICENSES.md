# Quack Sound Licenses

The SDK ships two short duck quack sounds. Both are CC0 1.0 (public domain
dedication). No attribution is required. This file records the source and the
exact processing steps for reproducibility.

## Quack A: form open

- File: `quack-open.caf` (iOS), `quack_open.ogg` (Android).
- Title: Cartoon - Duck Quack.
- Author: Breviceps.
- Source: <https://freesound.org/people/Breviceps/sounds/445960>
- License: CC0 1.0 Universal. <https://creativecommons.org/publicdomain/zero/1.0/>
- Original file: `445960__breviceps__cartoon-duck-quack.wav`.
- Download used: `https://cdn.freesound.org/previews/445/445960_9159316-hq.mp3`.

## Quack B: send success

- File: `quack-sent.caf` (iOS), `quack_sent.ogg` (Android).
- Title: Duck Quacking Twice.
- Author: OwennewO.
- Source: <https://freesound.org/people/OwennewO/sounds/719109>
- License: CC0 1.0 Universal. <https://creativecommons.org/publicdomain/zero/1.0/>
- Original file: `719109__owennewo__duck-quacking-twice.wav`.
- Download used: `https://cdn.freesound.org/previews/719/719109_11244040-hq.mp3`.

## Processing

Tools: ffmpeg 9.1 and afconvert (macOS).

Quack A is 383 ms at the source. Quack B is 541 ms at the source. Both files
are trimmed under 0.5 s. Each file fades out at the tail. Each file is
normalized to about -16 LUFS with a -1.5 dBTP ceiling. No pitch shift is used.
Quack B is a double quack, so the two sounds are clearly different.

```bash
# Quack A (open): trim to 383 ms, fade the last 60 ms.
ffmpeg -y -i a.mp3 \
  -af "atrim=0:0.383,asetpts=PTS-STARTPTS,afade=t=out:st=0.323:d=0.060,loudnorm=I=-16:TP=-1.5:LRA=11" \
  -ar 22050 -ac 1 a.wav

# Quack B (sent): trim to 470 ms, fade the last 70 ms.
ffmpeg -y -i b.mp3 \
  -af "atrim=0:0.470,asetpts=PTS-STARTPTS,afade=t=out:st=0.400:d=0.070,loudnorm=I=-16:TP=-1.5:LRA=11" \
  -ar 22050 -ac 1 b.wav

# iOS: mono 16-bit CAF at 22.05 kHz.
afconvert -f caff -d LEI16@22050 -c 1 a.wav quack-open.caf
afconvert -f caff -d LEI16@22050 -c 1 b.wav quack-sent.caf

# Android: Ogg Vorbis, stereo (the ffmpeg native encoder needs two channels).
ffmpeg -y -i a.wav -c:a vorbis -strict -2 -q:a 3 -ac 2 quack-open.ogg
ffmpeg -y -i b.wav -c:a vorbis -strict -2 -q:a 3 -ac 2 quack-sent.ogg
```

## Size check

| File | Bytes | Duration |
| :--- | ---: | ---: |
| `quack-open.caf` | 20986 | 0.383 s |
| `quack-sent.caf` | 24824 | 0.470 s |
| `quack-open.ogg` | 7430 | 0.383 s |
| `quack-sent.ogg` | 6511 | 0.470 s |

Each file is under 30 KB.