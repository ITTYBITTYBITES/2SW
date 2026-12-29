# Slingshot Solar

A neon slingshot arcade game that runs in the browser. Pull the sling, release,
and let ricochets clean up the field. Chain hits in a single shot for
multipliers, clear 12 hand-built levels, then survive the endless waves.

**Standalone and self-contained.** This folder is not part of the Flutter app in
the repository root: it is plain HTML + canvas + JavaScript with no build step,
no dependencies, and no asset files. It exists so the same "one more go" feel
can be played in a browser.

## Run it

Any static file server works:

```bash
python3 -m http.server 8000 --directory slingshot
# then open http://localhost:8000
```

Opening `slingshot/index.html` directly from disk also works — there is nothing
to fetch.

## Controls

| Action | Touch / mouse | Keyboard |
| --- | --- | --- |
| Aim | drag anywhere in the playfield | `←` `→` (also `A` / `D`) |
| Power | drag distance from the sling | `↑` `↓` (also `W` / `S`) |
| Fire | release the drag | `Space` / `Enter` |
| Pause | — | `P` / `Esc` |
| Retry level | — | `R` |
| Mute | speaker button (top right) | `M` |

Pulling back and releasing works like a real slingshot: the further the drag,
the faster the orb. A tap with no drag does not fire, so you cannot lose a shot
by accident.

## How scoring works

- **Hit** — 100 points × the combo count. Two targets in one shot means
  100 + 200; three means 100 + 200 + 300.
- **Bullseye** — landing near a target's core adds 75.
- **Shots saved** — every unspent shot is worth 150 when the level ends.
- **Clear bonus** — 400 + 100 per level.
- **Flawless** — clear a level without wasting a shot for +1000.
- Your best score is kept in `localStorage` (`sling.best`), along with the mute
  preference (`sling.muted`).

Running out of shots fails the level and rolls the score back to where the level
started, so retrying never costs you anything but time.

## Difficulty curve

- Levels 1–12 are named and hand-shaped: static targets first, then swaying,
  orbiting and drifting ones, then bumper ricochets, gravity wells and crosswind.
- From level 13 the game generates endless waves: more targets, faster motion,
  stronger wells and wind, and a tighter shot budget relative to the target
  count.

Every wave — hand-built or generated — goes through a fairness pass before you
see it (`fairnessClearance` in `game.js`). A candidate layout is simulated
against a grid of aims; it is only accepted if every target can be touched by a
non-needle shot **and** the whole field can be covered inside the shot budget. A
layout that only works with one exact angle is re-rolled, up to five times, and a
stubborn case gets two extra shots rather than an unwinnable board.

## Tech notes

- Fixed 960×540 playfield, letterboxed and scaled to any window; device pixel
  ratio aware. Portrait screens get a "rotate your device" gate (with an escape
  hatch) because the slingshot layout needs the width.
- Fixed-timestep physics (1/120 s) with semi-implicit Euler, so the trajectory
  preview and the real shot agree.
- The preview uses the same integrator as the live projectile, which is why
  ricochet paths and gravity-well bends are shown honestly before you commit.
- Sound is synthesised at runtime with WebAudio oscillators and a short noise
  buffer — no audio files. The context is unlocked on the first user gesture.
- Targets are forgiving by 5 px beyond their visual radius so near-misses feel
  fair rather than robbed.

## Layout

```
slingshot/
├── index.html   # markup, viewport meta, canvas host
├── game.js      # the whole game: levels, physics, input, rendering, audio
└── README.md
```

`game.js` is organised in numbered sections (constants → utils → audio → levels →
physics → state → lifecycle → effects → update → render → input → loop). A
`window.__sling` debug handle exposes state and helpers for poking at the game
from the console.
