# 06 — Art Asset Brief (for the Art AI Agent)

Status: ASSETS GENERATED (`assets/manifest.json`). This brief is
the production spec for the art agent. Visual north star:
`uploads/1798028566091.jpg` (the 4-phone mockup). App name:
**The 2-Second Witness**.

## 1. Style anchors (locked)

- **Editorial dark-slate sci-fi:** near-black blue canvas, hairline
  dividers, generous negative space, typographic hierarchy doing the
  work. Glowing tunnel rings and optical accents only where the
  gameplay or a reward needs them — never decorative clutter.
- **High contrast:** one bright accent per composition. Shapes, seals,
  and frames must read at small sizes (32–48 px).
- **Subtle optical glow:** soft halo behind a focal object, never a
  neon smear. One light source per image, consistent direction.
- **Clean silhouettes:** crisp edges, flat vector-style fills, minimal
  shading. No photorealism, no painterly texture.
- **Zero text baked into images:** all labels, numbers, prices, and
  UI copy are rendered by the app. Artwork is icons, silhouettes,
  frames, and backgrounds only.
- **Consistent crop and lighting across a set:** every operative and
  every seal in a set shares the same camera, light direction, and
  baseline. If one asset changes, the whole set is regenerated.

## 2. Visual tokens (exact — use these, nothing else)

| Token | Hex | Use |
|---|---|---|
| Canvas | `#05070A` | App background, icon field |
| Surface | `#0D1320` | Cards, sheets, icon background |
| Volt | `#CCFF00` | Theme VOLT, primary accent |
| Cyan | `#00E5FF` | Theme CYAN, primary stimulus colour |
| Gold | `#FFB703` | Theme GOLD, Director highlight, envelope seal |
| Crimson | `#FF2A55` | Theme CRIMSON, wrong / breach accent |
| Violet | `#9D4EDD` | Theme VIOLET |
| Solaris | `#FF8C42` | Season skin |
| Chronos | `#E03A8A` | Season skin |
| Ice | `#E8F6FF` | Season skin / stimulus ICE |
| Text primary | `#F2F7FA` | On-dark text |
| Text secondary | `#8A9BA8` | Muted text |

Stimulus colours (gameplay): RED `#FF3B5C`, VOLT `#CCFF00`, CYAN
`#00E5FF`, GOLD `#FFB703`, VIOLET `#9D4EDD`, ICE `#E8F6FF`.
Stimulus shapes: SQUARE, CIRCLE, TRIANGLE, DIAMOND, HEXAGON, BAR.
Directions: left, right, up, down arrows.

## 3. Stimulus assets (optional backup / reference only)

Stimuli are **drawn procedurally** in code (shape + colour + arrow). The
sheets in `assets/art_reference/stimulus/` lock the silhouettes and are
not bundled:

- `shapes_reference.png`: 6 shapes × 4 arrow directions.
- `stimulus_fill_matrix.png`: 6 shapes × 6 stimulus colours.

**Arrow placement (locked): the arrow is INSIDE the shape**, matching the
mockup's Active Run screen and the feature graphic. Fill is `#E8F6FF` with
a `#05070A` outline on every stimulus colour, including ICE. No glow or
drop shadow.

Geometry for `stimulus_card.dart`, in units where the shape's bounding box
is 160 wide, centred on (0,0), y down, arrow pointing right:

| Item | Value |
|---|---|
| Arrow polygon | (-40,-7) (13.1,-7) (-0.95,-21.05) (8.95,-30.95) (39.9,0) (8.95,30.95) (-0.95,21.05) (13.1,7) (-40,7) |
| Outline | 6 outside the arrow, round joins; same weight on every shape |
| Rotation | right 0°, down 90°, left 180°, up -90° |
| TRIANGLE | arrow centre moves to y = +30; arrow scale 0.85 in all directions |
| BAR | shape is 160×64; arrow scale 0.58 in all directions |
| HEXAGON | flat top, points left and right |

- Every shape is 160 wide and shares one centre point.
- The arrow plus outline must stay fully inside the shape
  (`assets/tools/build.py` checks all 24 combinations).

## 4. Roster & outfits

### Starter roster (5 operatives)

| ID | Name | Role | Affinity | Rarity | Accent |
|---|---|---|---|---|---|
| `op_01` | VESPER | Field operative | GENERAL | COMMON | `#E8F6FF` |
| `op_02` | KROMA | Optical analyst | COLOR | RARE | `#00E5FF` + `#CCFF00` |
| `op_03` | AXIOM | Geometric specialist | SHAPE | RARE | `#9D4EDD` |
| `op_04` | VECTOR | Telemetry scout | DIRECTION | EPIC | `#FFB703` |
| `op_05` | NULL | Senior archivist | GENERAL (provisional) | EPIC (provisional) | `#FF2A55` |

Portrait accents are **character identity, not rarity**. Rarity is shown
by the accent colour of the frame the app draws.

### Two images per operative

- `op_0X.png`: **signature portrait** with the character's own hood,
  visor, coat or mask. Used for avatars, profile and roster cards. Never
  draw modular layers over it.
- `op_0X_base.png`: the same person in a plain undersuit. Used as soon as
  any modular layer is equipped.

### Modular layers

Every layer fits every base. Draw order: base, outfit, rig, visor
(manifest `zIndex` 0 to 3). Layers are cosmetic only.

| Slot | COMMON | RARE | EPIC | LEGENDARY |
|---|---|---|---|---|
| outfit | `outfit_field_jacket` | `outfit_signal_shell` | `outfit_phantom_cloak` | `outfit_director_coat` |
| rig | `outfit_comms_harness` | `outfit_optic_rig` | `outfit_tether_rig` | `outfit_warden_rig` |
| visor | `outfit_tac_glasses` | `outfit_scan_visor` | `outfit_prism_mask` | `outfit_oracle_visor` |

Cosmetic names and emblems must not suggest gameplay shields or the
lifetime anchor entitlement. `outfit_warden_rig` carries a neutral lozenge
crest for this reason.

### Asset spec

- All roster art: `512×512` PNG, transparent, same head-and-shoulders
  crop, scale, bust anchor and top-centre light.
- No background plate, vignette or nameplate. The app draws the frame and
  label.
- Names are lowercase with underscores and match `manifest.json` exactly.
- Coin-shop outfits use the same pattern plus the manifest flag
  `coinShop: true` (see `02_...`); add that field to
  `manifest.schema.json` when it is first used.

## 5. Commendation Seals / Stamps

Flat vector-style monochrome badges with one accent colour. These are
the **11 derived stamps** in `docs/03_PROGRESSION_AND_SEASONAL.md`:

SHARP EYE, STREAK KEEPER, DEEP DIVER, ZERO BLINK, COLOUR WATCH,
SHAPE EYE, DIRECTION SENSE, MULTI-CARD MASTER, CASE ACE, VETERAN,
PRESTIGE STAR.

- Format: `256×256` PNG in `assets/seals/`, SVG masters in `assets/svg/`,
  transparent background.
- One central glyph per seal (eye, flame, anchor, blank-face,
  colour-wheel, shape, arrow, stacked cards, case file, star, crown)
  inside a shared hexagonal badge outline.
- Monochrome body (Ice `#E8F6FF` on transparent) with a single accent
  edge colour per seal. Un-earned seals render in secondary grey
  (`#8A9BA8`) — the app tints, the art stays neutral.
- No text inside the seal. The app labels every seal.

## 6. Dossier Frames & Envelopes

- **Classified envelope icon:** `512×512` PNG, transparent. A sealed
  manila-style envelope in dark slate with a Gold (`#FFB703`) wax seal.
  No address, no text, no postmark.
- **Reward crate icon:** `512×512` PNG, transparent. A small dark-slate
  crate with a Gold latch, flat style. No text.
- **Frame borders:** `512×512` PNG, transparent centre:
  `frame_first_witness` (Cyan), `frame_seven_day` (Solaris),
  `frame_thirty_day` (Gold). All ink stays in the outer 96 px, so the
  clear centre is 320×320; scale the portrait to fit inside it.
- Frames are borders only — no portraits, no text inside.

## 7. App Icon & Store Graphic

- **Play Store icon:** `icon_play_512.png`, `512×512`. Cyan witness eye
  with a prism iris and a Volt outer rim on `#05070A`. No text.
- **Feature graphic:** `feature_graphic_1024x500.png`. Tunnel rings in
  Cyan and Violet on the right with the cyan triangle stimulus (arrow
  inside); clean dark space on the left. No baked-in title text.
- **Web favicon:** `favicon_web.png`, `256×256`, simplified eye mark.

## 8. Tunnel / optic backgrounds (supporting art only)

The tunnel is a procedural painter (see `05_...`) and must run without any
of these images.

- **Rig swatches (bundled):** `swatches/swatch_<theme>.png`, `192×192`,
  opaque square, centred rings. The app clips them to a circle.
- **Full plates (reference only, not bundled):**
  `art_reference/optics/optic_<theme>.png`, `1080×1920`.
- Themes: volt, cyan, gold, crimson, violet, solaris, chronos, ice. One
  accent colour each, no shapes, text or characters.

## 9. Do Not (locked)

- No baked-in text, labels, numbers, prices, or watermarks anywhere.
- No inconsistent lighting, camera, or crop within a set.
- No neon clutter, gradients of more than two colours, or glow spam.
- No photorealism, 3D renders, or painterly texture.
- No trademarked logos, real faces, or identifiable real people.
- No asset that duplicates another operative's silhouette or glyph.
- Do not export anything other than the formats/sizes above.
