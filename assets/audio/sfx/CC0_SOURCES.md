# Gameplay Music Sources

The shipped gameplay playlist contains edited, level-matched excerpts from two works selected during listening review. Both are dedicated to the public domain under **CC0 1.0 Universal**.

## Observing the Star

- **Creator:** yd
- **OpenGameArt title:** Another space background track
- **Source page:** https://opengameart.org/content/another-space-background-track
- **Source archive:** https://opengameart.org/sites/default/files/ObservingTheStar.zip
- **Source file:** `ObservingTheStar.ogg`
- **License:** CC0 1.0 Universal — https://creativecommons.org/publicdomain/zero/1.0/
- **Verified source SHA-256:** `d208059cbe7b21154a9b7844d98ac9ad754617a5a321c5e507d203a907abe665`
- **Derived files:** `gameplay_01_observing.ogg`, `gameplay_03_observing.ogg`, `gameplay_05_observing.ogg`

## Transmission

- **Creator:** SRG774
- **OpenGameArt title:** Dark Sci-Fi Audio Pack
- **Source page:** https://opengameart.org/comment/112658
- **Source file:** https://opengameart.org/sites/default/files/transmission_1.ogg
- **License:** CC0 1.0 Universal — https://creativecommons.org/publicdomain/zero/1.0/
- **Verified source SHA-256:** `5749841250bf836795f9f83334dc46bc1debf5cf13700a48ab3a873662f64d7e`
- **Derived files:** `gameplay_02_transmission.ogg`, `gameplay_04_transmission.ogg`, `gameplay_06_transmission.ogg`

## Processing

`tools/build_gameplay_music_suite.py` verifies both source hashes, creates six alternating stereo excerpts, applies short click-prevention edge ramps, level-matches the excerpts, and writes Ogg Vorbis files. No Pulse, Urgent, Airy, Sector, or generated sine-pad track is included in the runtime playlist.

Attribution is not legally required by CC0, but this record is retained for provenance and appreciation of the creators.
