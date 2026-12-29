/* ============================================================================
   SLINGSHOT SOLAR
   A one-more-go browser slingshot game. Zero dependencies, zero build step.

   - Drag anywhere (mouse / touch) to pull the sling, release to fire.
   - Keyboard: ←/→ aim, ↑/↓ power, SPACE fire, P pause, R retry.
   - Score with combo multipliers, bullseyes, leftover-shot bonuses, and
     flawless clears.
   - 12 hand-tuned levels, then endless procedural levels that keep ramping.
   ========================================================================= */
(() => {
  'use strict';

  /* ============================== 1. constants ============================ */

  const W = 960;              // logical world size (letterboxed to the viewport)
  const H = 540;
  const ANCHOR = { x: 152, y: 366 };
  const MAX_PULL = 132;       // furthest the sling can be drawn back
  const MAX_SPEED = 1020;     // px/s at full pull
  const GRAV = 820;           // px/s^2
  const PROJ_R = 9;
  const TARGET_GRACE = 5;     // forgiveness margin on target collisions
  const HPHYS = 1 / 120;      // fixed physics step
  const TRAIL_MAX = 44;
  const TAU = Math.PI * 2;
  const MIN_ANGLE = -1.5;     // nearly straight up
  const MAX_ANGLE = 0.32;     // slightly downward

  const C = {
    text: '#eaf6ff',
    dim: 'rgba(150,175,220,0.85)',
    faint: 'rgba(120,145,190,0.7)',
    cyan: '#57e8ff',
    mint: '#9dff6e',
    violet: '#c79bff',
    amber: '#ffc85c',
    pink: '#ff7ad9',
    ice: '#9df3ff',
  };

  /* ================================ 2. utils ============================== */

  const clamp = (v, a, b) => (v < a ? a : v > b ? b : v);
  const lerp = (a, b, t) => a + (b - a) * t;
  const rand = (a, b) => a + Math.random() * (b - a);

  function hexA(hex, a) {
    const n = parseInt(hex.slice(1), 16);
    return `rgba(${(n >> 16) & 255},${(n >> 8) & 255},${n & 255},${a})`;
  }

  function mulberry32(seed) {
    let a = seed >>> 0;
    return function () {
      a = (a + 0x6d2b79f5) >>> 0;
      let t = a;
      t = Math.imul(t ^ (t >>> 15), 1 | t);
      t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
  }

  const store = {
    get(key, fallback) {
      try {
        const raw = window.localStorage.getItem(key);
        return raw === null ? fallback : JSON.parse(raw);
      } catch (err) {
        return fallback;
      }
    },
    set(key, value) {
      try {
        window.localStorage.setItem(key, JSON.stringify(value));
      } catch (err) {
        /* private mode / quota — high score just won't persist */
      }
    },
  };

  /* ================================ 3. audio ==============================
     Tiny WebAudio synth: no asset files, unlocked on the first user gesture. */

  const Sfx = (() => {
    let ac = null;
    let master = null;
    let muted = !!store.get('sling.muted', false);
    let noiseBuf = null;

    function ensure() {
      if (ac) {
        if (ac.state === 'suspended') ac.resume().catch(() => {});
        return ac;
      }
      const AC = window.AudioContext || window.webkitAudioContext;
      if (!AC) return null;
      try {
        ac = new AC();
      } catch (err) {
        return null;
      }
      master = ac.createGain();
      master.gain.value = muted ? 0 : 0.5;
      master.connect(ac.destination);
      // one second of white noise, reused for percussive hits
      noiseBuf = ac.createBuffer(1, ac.sampleRate * 0.4, ac.sampleRate);
      const data = noiseBuf.getChannelData(0);
      for (let i = 0; i < data.length; i++) data[i] = Math.random() * 2 - 1;
      return ac;
    }

    function tone(opts) {
      if (muted) return;
      const a = ensure();
      if (!a) return;
      const { freq = 440, freq2 = 0, dur = 0.15, type = 'sine', gain = 0.25, delay = 0 } = opts;
      const t0 = a.currentTime + delay;
      const osc = a.createOscillator();
      const g = a.createGain();
      osc.type = type;
      osc.frequency.setValueAtTime(Math.max(20, freq), t0);
      if (freq2) osc.frequency.exponentialRampToValueAtTime(Math.max(20, freq2), t0 + dur);
      g.gain.setValueAtTime(0.0001, t0);
      g.gain.exponentialRampToValueAtTime(Math.max(0.0002, gain), t0 + 0.012);
      g.gain.exponentialRampToValueAtTime(0.0001, t0 + dur);
      osc.connect(g);
      g.connect(master);
      osc.start(t0);
      osc.stop(t0 + dur + 0.03);
    }

    function noise(opts) {
      if (muted) return;
      const a = ensure();
      if (!a || !noiseBuf) return;
      const { dur = 0.15, gain = 0.15, freq = 1400, q = 1, delay = 0 } = opts;
      const t0 = a.currentTime + delay;
      const src = a.createBufferSource();
      src.buffer = noiseBuf;
      const filter = a.createBiquadFilter();
      filter.type = 'bandpass';
      filter.frequency.setValueAtTime(freq, t0);
      filter.Q.value = q;
      const g = a.createGain();
      g.gain.setValueAtTime(0.0001, t0);
      g.gain.exponentialRampToValueAtTime(gain, t0 + 0.01);
      g.gain.exponentialRampToValueAtTime(0.0001, t0 + dur);
      src.connect(filter);
      filter.connect(g);
      g.connect(master);
      src.start(t0);
      src.stop(t0 + dur + 0.02);
    }

    return {
      unlock() {
        ensure();
      },
      launch() {
        tone({ freq: 560, freq2: 130, dur: 0.24, type: 'triangle', gain: 0.22 });
        noise({ dur: 0.18, gain: 0.1, freq: 2200, q: 0.8 });
      },
      hit(combo) {
        const f = 540 * Math.pow(1.085, Math.min(combo - 1, 14));
        tone({ freq: f, dur: 0.17, type: 'sine', gain: 0.26 });
        tone({ freq: f * 2, dur: 0.08, type: 'square', gain: 0.05 });
      },
      bumper() {
        tone({ freq: 190, freq2: 95, dur: 0.1, type: 'square', gain: 0.1 });
        noise({ dur: 0.06, gain: 0.06, freq: 900 });
      },
      captured() {
        tone({ freq: 120, freq2: 38, dur: 0.42, type: 'sawtooth', gain: 0.14 });
      },
      clear() {
        [523, 659, 784, 1046].forEach((f, i) =>
          tone({ freq: f, dur: 0.32, type: 'triangle', gain: 0.18, delay: i * 0.085 })
        );
      },
      fail() {
        tone({ freq: 220, freq2: 70, dur: 0.5, type: 'sawtooth', gain: 0.16 });
      },
      click() {
        tone({ freq: 900, dur: 0.05, type: 'square', gain: 0.07 });
      },
      toggleMute() {
        muted = !muted;
        if (master) master.gain.value = muted ? 0 : 0.5;
        store.set('sling.muted', muted);
        if (!muted) tone({ freq: 740, dur: 0.08, type: 'triangle', gain: 0.14 });
        return muted;
      },
      sync() {
        if (master) master.gain.value = muted ? 0 : 0.5;
      },
      isMuted() {
        return muted;
      },
    };
  })();

  /* ================================ 4. levels ============================= */

  const LEVEL_NAMES = [
    'FIRST LIGHT', 'DRIFT', 'ORBIT', 'RICOCHET', 'DEEP WELL', 'TWIN MOONS',
    'CROSSWIND', 'ORBITAL STORM', 'NEEDLE THREAD', 'EVENT HORIZON',
    'SOLAR FLARE', 'FINAL ORBIT',
  ];

  function targetPos(t, time) {
    switch (t.kind) {
      case 'sway':
        return {
          x: t.x + Math.sin(time * t.sw + t.ph) * t.amp,
          y: t.y + Math.cos(time * t.sw * 0.8 + t.ph) * t.amp * 0.75,
        };
      case 'orbit':
        return {
          x: t.cx + Math.cos(time * t.sw + t.ph) * t.amp,
          y: t.cy + Math.sin(time * t.sw + t.ph) * t.amp,
        };
      default:
        return { x: t.x, y: t.y };
    }
  }

  // One generated candidate layout. `attempt` re-rolls the seed so the
  // fairness pass below can pick a clean wave.
  function buildLevel(n, attempt) {
    const rnd = mulberry32((0x9e3779b9 ^ Math.imul(n | 0, 0x85ebca6b) ^ Math.imul(attempt + 1, 0x27d4eb2f)) >>> 0);
    const endless = n > 12;
    const diff = clamp((n - 1) / 14, 0, 1);
    const speedMul = endless ? Math.min(1.7, 1 + (n - 12) * 0.06) : 1;

    const count = endless
      ? Math.min(8, 6 + Math.floor((n - 12) / 2))
      : clamp(2 + Math.round((n - 1) * 0.4), 2, 6);
    // Endless waves get one shot per target (plus scoring pressure from
    // leftover-shot bonuses); hand-built levels are tighter, since combos
    // are the intended answer there.
    let shots = endless
      ? Math.max(3, count)
      : Math.max(2, Math.round(count * 0.72));
    if (n <= 3) shots += 1;

    const targets = [];
    const minX = 408, maxX = 884, minY = 104, maxY = 440;

    for (let i = 0; i < count; i++) {
      let x = minX + rnd() * (maxX - minX);
      let y = minY + rnd() * (maxY - minY);
      for (let tries = 0; tries < 60; tries++) {
        x = minX + rnd() * (maxX - minX);
        y = minY + rnd() * (maxY - minY);
        const farFromOthers = targets.every((t) => Math.hypot(t.x - x, t.y - y) > 92);
        const farFromSling = Math.hypot(x - ANCHOR.x, y - ANCHOR.y) > 240;
        if (farFromOthers && farFromSling) break;
      }

      const wSway = n >= 2 ? 0.2 + 0.18 * diff : 0;
      const wOrbit = n >= 4 ? 0.24 + 0.2 * diff : 0;
      const wDrift = n >= 7 ? 0.2 + 0.24 * diff : 0;
      const roll = rnd() * (1 + wSway + wOrbit + wDrift);
      let kind = 'static';
      if (roll < wSway) kind = 'sway';
      else if (roll < wSway + wOrbit) kind = 'orbit';
      else if (roll < wSway + wOrbit + wDrift) kind = 'drift';

      const t = {
        x, y, cx: x, cy: y, r: 19, kind, hit: false,
        ph: rnd() * TAU, amp: 0, sw: 0, vx: 0, vy: 0,
      };
      if (kind === 'sway') {
        t.amp = 22 + rnd() * 32;
        t.sw = (0.5 + rnd() * 0.7) * speedMul;
        t.r = 18;
      } else if (kind === 'orbit') {
        t.amp = 32 + rnd() * 34;
        t.sw = (0.5 + rnd() * 0.55) * speedMul * (rnd() < 0.5 ? -1 : 1);
        t.r = 17;
      } else if (kind === 'drift') {
        const ang = rnd() * TAU;
        const sp = (34 + rnd() * 46) * speedMul;
        t.vx = Math.cos(ang) * sp;
        t.vy = Math.sin(ang) * sp * 0.7;
        t.r = 17;
      }
      targets.push(t);
    }

    const bumpers = [];
    const nBump = n >= 4 ? Math.min(4, 1 + Math.floor((n - 4) / 2)) : 0;
    for (let i = 0; i < nBump; i++) {
      for (let tries = 0; tries < 90; tries++) {
        const r = 22 + rnd() * 15;
        const x = 430 + rnd() * (880 - 430);
        const y = 110 + rnd() * (420 - 110);
        if (Math.hypot(x - ANCHOR.x, y - ANCHOR.y) < 250) continue;
        if (targets.some((t) => Math.hypot(t.x - x, t.y - y) < r + 86)) continue;
        if (bumpers.some((b) => Math.hypot(b.x - x, b.y - y) < b.r + r + 70)) continue;
        bumpers.push({ x, y, r });
        break;
      }
    }

    const wells = [];
    const nWells = n >= 5 ? (n >= 9 ? Math.min(2, 1 + Math.floor((n - 9) / 6)) : 1) : 0;
    for (let i = 0; i < nWells; i++) {
      let placed = false;
      for (let relax = 0; relax < 3 && !placed; relax++) {
        const targetGap = [130, 112, 96][relax];
        const bumperGap = [90, 70, 50][relax];
        for (let tries = 0; tries < 120; tries++) {
          const x = 470 + rnd() * (860 - 470);
          const y = 140 + rnd() * (420 - 140);
          if (Math.hypot(x - ANCHOR.x, y - ANCHOR.y) < 290) continue;
          if (targets.some((t) => Math.hypot(t.x - x, t.y - y) < targetGap)) continue;
          if (bumpers.some((b) => Math.hypot(b.x - x, b.y - y) < b.r + bumperGap)) continue;
          if (wells.some((w) => Math.hypot(w.x - x, w.y - y) < 200)) continue;
          wells.push({
            x, y, r: 80, core: 27,
            strength: (2.6 + rnd() * 1.0) * 1e7 * (endless ? 1.18 : 1),
            spin: rnd() < 0.5 ? -1 : 1,
          });
          placed = true;
          break;
        }
      }
    }

    const wind = { x: 0, y: 0 };
    if (n >= 7) wind.x = (rnd() < 0.5 ? -1 : 1) * (70 + 150 * diff) * (endless ? 1.2 : 1);

    return {
      n,
      name: n <= 12 ? LEVEL_NAMES[n - 1] : 'ENDLESS ' + (n - 12),
      targets, bumpers, wells, wind, shots, count,
    };
  }

  /* ---- fairness pass ----------------------------------------------------
     A wave is only handed to the player if (a) every target can be touched by
     at least one aim and (b) its targets can all be covered inside the shot
     budget by straightforward aim search. Bad geometry (a target tucked in a
     bumper pocket, a black hole squatting on every arc) gets re-rolled.

     All of it runs against a precomputed shot table, so the whole check costs
     a few dozen simulations regardless of target count. */

  function simulatedShot(lvl, angle, power) {
    const dir = { x: Math.cos(angle), y: Math.sin(angle) };
    const b = {
      x: ANCHOR.x + dir.x * 22,
      y: ANCHOR.y + dir.y * 22,
      vx: dir.x * power * MAX_SPEED,
      vy: dir.y * power * MAX_SPEED,
      r: PROJ_R,
      age: 0,
    };
    const hits = [];
    for (let i = 0; i < 420; i++) {
      stepBody(b, lvl, HPHYS, null);
      for (let j = 0; j < lvl.targets.length; j++) {
        if (hits.indexOf(j) >= 0) continue;
        const t = lvl.targets[j];
        const p = targetPos(t, b.age);
        if (Math.hypot(p.x - b.x, p.y - b.y) < t.r + PROJ_R + TARGET_GRACE) hits.push(j);
      }
      if (b.age > 3.5) break;
      if (b.age > 0.9 && Math.hypot(b.vx, b.vy) < 55) break;
    }
    return hits;
  }

  // Aims are sampled on a grid. A hit only counts as "reliable" when a
  // neighbouring angle at the same power also lands it, which keeps needle
  // shots (one exact angle in the whole level) out of the level design.
  const GUARD_ANGLES = 48;
  const GUARD_POWERS = [0.5, 0.65, 0.8, 0.92, 1];

  function shotTable(lvl) {
    const table = [];
    for (let ai = 0; ai < GUARD_ANGLES; ai++) {
      const angle = MIN_ANGLE + (ai / (GUARD_ANGLES - 1)) * (MAX_ANGLE - MIN_ANGLE);
      for (let pi = 0; pi < GUARD_POWERS.length; pi++) {
        table.push({ ai, pi, hits: simulatedShot(lvl, angle, GUARD_POWERS[pi]) });
      }
    }
    const idx = (ai, pi) => ai * GUARD_POWERS.length + pi;
    for (const shot of table) {
      const neighbours = [];
      if (shot.ai > 0) neighbours.push(idx(shot.ai - 1, shot.pi));
      if (shot.ai < GUARD_ANGLES - 1) neighbours.push(idx(shot.ai + 1, shot.pi));
      shot.reliable = shot.hits.filter((target) =>
        neighbours.some((n) => table[n].hits.indexOf(target) >= 0)
      );
    }
    return table;
  }

  function fairnessClearance(lvl) {
    const table = shotTable(lvl);
    const n = lvl.targets.length;
    const covered = new Array(n).fill(false);
    for (const shot of table) for (const i of shot.reliable) covered[i] = true;
    const reachable = covered.every(Boolean);

    const hit = new Array(n).fill(false);
    let used = 0;
    while (used < lvl.shots && !hit.every(Boolean)) {
      let best = null;
      let bestCount = 0;
      for (const shot of table) {
        let c = 0;
        for (const i of shot.reliable) if (!hit[i]) c++;
        if (c > bestCount) {
          bestCount = c;
          best = shot;
        }
      }
      if (!best || bestCount === 0) break;
      for (const i of best.reliable) hit[i] = true;
      used++;
    }
    return { reachable, cleared: hit.every(Boolean), used };
  }

  function makeLevel(n) {
    let fallback = null;
    let fallbackScore = -1;
    for (let attempt = 0; attempt < 5; attempt++) {
      const lvl = buildLevel(n, attempt);
      const check = fairnessClearance(lvl);
      if (check.reachable && check.cleared) return lvl;
      const progress = check.cleared ? lvl.targets.length : check.used;
      if (progress > fallbackScore) {
        fallbackScore = progress;
        fallback = lvl;
      }
    }
    // Five rolls and nothing clean: most promising layout, plus safety shots.
    fallback.shots += 2;
    return fallback;
  }

  /* ================================ 5. physics =========================== */

  function accelAt(x, y, lvl) {
    let ax = lvl.wind.x;
    let ay = GRAV + lvl.wind.y;
    const soft = 80;
    const soft2 = soft * soft;
    for (let i = 0; i < lvl.wells.length; i++) {
      const w = lvl.wells[i];
      const dx = w.x - x;
      const dy = w.y - y;
      const d2 = dx * dx + dy * dy;
      const denom = d2 + soft2;
      const inv = 1 / Math.sqrt(denom);
      const f = w.strength / denom;
      ax += dx * inv * f;
      ay += dy * inv * f;
    }
    return { x: ax, y: ay };
  }

  // One fixed physics step. Bumps into bumpers, bounces off the containment
  // field, and reports events for sound/particles on the live projectile.
  function stepBody(b, lvl, h, ev) {
    const a = accelAt(b.x, b.y, lvl);
    b.vx += a.x * h;
    b.vy += a.y * h;
    const sp = Math.hypot(b.vx, b.vy);
    if (sp > 2400) {
      b.vx *= 2400 / sp;
      b.vy *= 2400 / sp;
    }
    b.x += b.vx * h;
    b.y += b.vy * h;
    b.age += h;

    if (b.x - b.r < 0) {
      b.x = b.r;
      b.vx = Math.abs(b.vx) * 0.66;
      if (ev) ev.push({ type: 'wall', x: b.x, y: b.y });
    } else if (b.x + b.r > W) {
      b.x = W - b.r;
      b.vx = -Math.abs(b.vx) * 0.66;
      if (ev) ev.push({ type: 'wall', x: b.x, y: b.y });
    }
    if (b.y - b.r < 0) {
      b.y = b.r;
      b.vy = Math.abs(b.vy) * 0.66;
      if (ev) ev.push({ type: 'wall', x: b.x, y: b.y });
    } else if (b.y + b.r > H) {
      b.y = H - b.r;
      b.vy = -Math.abs(b.vy) * 0.66;
      if (ev) ev.push({ type: 'wall', x: b.x, y: b.y });
    }

    for (let i = 0; i < lvl.bumpers.length; i++) {
      const bu = lvl.bumpers[i];
      const dx = b.x - bu.x;
      const dy = b.y - bu.y;
      const rr = bu.r + b.r;
      const d2 = dx * dx + dy * dy;
      if (d2 < rr * rr) {
        const d = Math.sqrt(d2) || 0.001;
        const nx = dx / d;
        const ny = dy / d;
        b.x = bu.x + nx * (rr + 0.5);
        b.y = bu.y + ny * (rr + 0.5);
        const vn = b.vx * nx + b.vy * ny;
        if (vn < 0) {
          b.vx = (b.vx - 2 * vn * nx) * 0.86;
          b.vy = (b.vy - 2 * vn * ny) * 0.86;
          if (ev) ev.push({ type: 'bumper', x: b.x - nx * bu.r, y: b.y - ny * bu.r });
        }
      }
    }

    for (let i = 0; i < lvl.wells.length; i++) {
      const w = lvl.wells[i];
      if (Math.hypot(b.x - w.x, b.y - w.y) < w.core * 0.7) {
        if (ev) ev.push({ type: 'captured', x: w.x, y: w.y });
        break;
      }
    }
  }

  /* ================================ 6. state ============================= */

  const G = {
    state: 'title',          // title | aim | flight | clear | fail | paused
    level: 1,
    score: 0,
    best: Number(store.get('sling.best', 0)) || 0,
    levelStartScore: 0,
    shotsLeft: 0,
    shotsFired: 0,
    missedShots: 0,
    shotHits: 0,
    combo: 0,
    time: 0,
    banner: 0,
    bannerText: '',
    bannerSub: '',
    hintTime: 0,
    lvl: null,
    proj: null,
    trail: [],
    particles: [],
    rings: [],
    floats: [],
    shake: 0,
    acc: 0,
    aim: { angle: -0.85, power: 0.78 },
    inputMode: 'pointer',
    pointer: { x: 0, y: 0, down: false, inside: false, startX: 0, startY: 0, moved: false },
    keys: new Set(),
    buttons: [],
    panel: null,
    stateBeforePause: 'aim',
  };

  const isCoarse = (() => {
    try {
      return window.matchMedia('(pointer: coarse)').matches;
    } catch (err) {
      return 'ontouchstart' in window;
    }
  })();

  /* ============================== 7. lifecycle =========================== */

  function startGame() {
    G.score = 0;
    G.level = 1;
    startLevel(1);
  }

  function startLevel(n) {
    G.level = n;
    G.lvl = makeLevel(n);
    G.shotsLeft = G.lvl.shots;
    G.shotsFired = 0;
    G.missedShots = 0;
    G.shotHits = 0;
    G.combo = 0;
    G.proj = null;
    G.trail.length = 0;
    G.particles.length = 0;
    G.rings.length = 0;
    G.floats.length = 0;
    G.acc = 0;
    G.aim = { angle: -0.85, power: 0.78 };
    G.state = 'aim';
    G.levelStartScore = G.score;
    G.banner = 2.0;
    G.bannerText = 'LEVEL ' + n + ' — ' + G.lvl.name;
    G.bannerSub =
      G.lvl.targets.length + ' TARGETS · ' + G.lvl.shots + ' SHOTS' + (n > 12 ? ' · ENDLESS' : '');
    G.hintTime = 6;
  }

  function retryLevel() {
    startLevel(G.level);
    Sfx.click();
  }

  function nextLevel() {
    G.state = 'aim';
    G.panel = null;
    startLevel(G.level + 1);
    Sfx.click();
  }

  function pauseGame() {
    if (G.state !== 'aim' && G.state !== 'flight') return;
    G.stateBeforePause = G.state;
    G.state = 'paused';
    G.panel = null;
  }

  function resumeGame() {
    if (G.state !== 'paused') return;
    G.state = G.stateBeforePause;
    G.keys.clear();
    G.pointer.down = false;
  }

  function fire() {
    if (G.state !== 'aim' || G.shotsLeft <= 0) return;
    if (G.aim.power < 0.15) return;
    const dir = { x: Math.cos(G.aim.angle), y: Math.sin(G.aim.angle) };
    const speed = G.aim.power * MAX_SPEED;
    G.proj = {
      x: ANCHOR.x + dir.x * 22,
      y: ANCHOR.y + dir.y * 22,
      vx: dir.x * speed,
      vy: dir.y * speed,
      r: PROJ_R,
      age: 0,
    };
    G.trail.length = 0;
    G.shotsLeft--;
    G.shotsFired++;
    G.combo = 0;
    G.shotHits = 0;
    G.acc = 0;
    G.state = 'flight';
    G.hintTime = 0;
    G.shake = Math.max(G.shake, 3);
    Sfx.launch();
  }

  function endShot() {
    G.proj = null;
    G.trail.length = 0;
    G.acc = 0;
    if (G.shotHits === 0) G.missedShots++;
    if (G.state !== 'flight') return;
    if (G.lvl.targets.every((t) => t.hit)) {
      levelClear();
    } else if (G.shotsLeft > 0) {
      G.combo = 0;
      G.state = 'aim';
    } else {
      levelFail();
    }
  }

  function levelClear() {
    if (G.state === 'clear') return;
    G.state = 'clear';
    G.proj = null;
    const leftover = G.shotsLeft;
    const shotBonus = leftover * 150;
    const clearBonus = 400 + G.level * 100;
    const flawless = G.missedShots === 0 && G.shotsFired > 0;
    const flawlessBonus = flawless ? 1000 : 0;
    G.score += shotBonus + clearBonus + flawlessBonus;
    if (G.score > G.best) {
      G.best = G.score;
      store.set('sling.best', G.best);
    }
    const lines = [['Total score', String(G.score)]];
    if (leftover > 0) lines.push([leftover + ' shot' + (leftover === 1 ? '' : 's') + ' saved', '+' + shotBonus]);
    lines.push(['Clear bonus', '+' + clearBonus]);
    if (flawless) lines.push(['Flawless — no missed shots', '+' + flawlessBonus]);
    G.panel = {
      kind: 'clear',
      title: 'LEVEL ' + G.level + ' CLEARED',
      subtitle: G.lvl.name,
      lines,
    };
    G.shake = 8;
    Sfx.clear();
    celebrate();
  }

  function levelFail() {
    G.state = 'fail';
    G.score = G.levelStartScore;
    G.panel = {
      kind: 'fail',
      title: 'OUT OF SHOTS',
      subtitle: 'Retry the level — no score lost',
      lines: [],
    };
    G.shake = 10;
    Sfx.fail();
  }

  /* ================================ 8. effects =========================== */

  function burst(x, y, color, count = 16, speed = 260) {
    for (let i = 0; i < count; i++) {
      const a = Math.random() * TAU;
      const sp = speed * (0.25 + Math.random() * 0.9);
      G.particles.push({
        x, y,
        vx: Math.cos(a) * sp,
        vy: Math.sin(a) * sp,
        life: 0.45 + Math.random() * 0.5,
        max: 0.95,
        color,
        size: 1.4 + Math.random() * 2.6,
        drag: 2.4,
        grav: 110,
      });
    }
  }

  function ring(x, y, r, maxR, color) {
    G.rings.push({ x, y, r, max: maxR, life: 1, color });
  }

  function floatText(x, y, text, color) {
    G.floats.push({ x, y, text, color, life: 1.15, max: 1.15 });
  }

  function celebrate() {
    for (let i = 0; i < 5; i++) {
      const x = rand(320, 900);
      const y = rand(80, 460);
      burst(x, y, [C.cyan, C.pink, C.amber, C.mint][i % 4], 12, 220);
      ring(x, y, 6, 90, C.ice);
    }
  }

  function updateFx(dt) {
    for (let i = G.particles.length - 1; i >= 0; i--) {
      const p = G.particles[i];
      p.life -= dt;
      if (p.life <= 0) {
        G.particles.splice(i, 1);
        continue;
      }
      p.vx -= p.vx * p.drag * dt;
      p.vy -= p.vy * p.drag * dt;
      p.vy += p.grav * dt;
      p.x += p.vx * dt;
      p.y += p.vy * dt;
    }
    for (let i = G.rings.length - 1; i >= 0; i--) {
      const r = G.rings[i];
      r.life -= dt * 1.7;
      r.r = lerp(r.r, r.max, Math.min(1, dt * 7));
      if (r.life <= 0) G.rings.splice(i, 1);
    }
    for (let i = G.floats.length - 1; i >= 0; i--) {
      const f = G.floats[i];
      f.life -= dt;
      f.y -= 26 * dt;
      if (f.life <= 0) G.floats.splice(i, 1);
    }
    G.shake = Math.max(0, G.shake - dt * 26);
  }

  /* ================================ 9. update =========================== */

  function updateTargets(dt) {
    const lvl = G.lvl;
    if (!lvl) return;
    for (const t of lvl.targets) {
      if (t.kind !== 'drift') continue;
      t.x += t.vx * dt;
      t.y += t.vy * dt;
      if (t.x < 350) {
        t.x = 350;
        t.vx = Math.abs(t.vx);
      } else if (t.x > W - 34) {
        t.x = W - 34;
        t.vx = -Math.abs(t.vx);
      }
      if (t.y < 46) {
        t.y = 46;
        t.vy = Math.abs(t.vy);
      } else if (t.y > H - 46) {
        t.y = H - 46;
        t.vy = -Math.abs(t.vy);
      }
    }
  }

  function applyKeyAim(dt) {
    if (G.state !== 'aim') return;
    const turn = 1.5;
    const powerRate = 1.1;
    let used = false;
    if (G.keys.has('arrowleft') || G.keys.has('a')) {
      G.aim.angle -= turn * dt;
      used = true;
    }
    if (G.keys.has('arrowright') || G.keys.has('d')) {
      G.aim.angle += turn * dt;
      used = true;
    }
    if (G.keys.has('arrowup') || G.keys.has('w')) {
      G.aim.power += powerRate * dt;
      used = true;
    }
    if (G.keys.has('arrowdown') || G.keys.has('s')) {
      G.aim.power -= powerRate * dt;
      used = true;
    }
    if (!used) return;
    G.aim.angle = clamp(G.aim.angle, MIN_ANGLE, MAX_ANGLE);
    G.aim.power = clamp(G.aim.power, 0.12, 1);
    G.inputMode = 'keys';
    G.hintTime = Math.max(G.hintTime, 1.2);
  }

  function checkTargetHits() {
    const p = G.proj;
    if (!p || G.state !== 'flight') return;
    for (const t of G.lvl.targets) {
      if (t.hit) continue;
      const pos = targetPos(t, G.time);
      const d = Math.hypot(pos.x - p.x, pos.y - p.y);
      if (d > t.r + p.r + TARGET_GRACE) continue;

      t.hit = true;
      G.combo++;
      G.shotHits++;
      const bull = d < t.r * 0.5;
      const pts = 100 * G.combo + (bull ? 75 : 0);
      G.score += pts;
      if (G.score > G.best) {
        G.best = G.score;
        store.set('sling.best', G.best);
      }

      const tone = t.kind === 'static' ? C.cyan : t.kind === 'sway' ? C.violet : t.kind === 'orbit' ? C.amber : C.mint;
      burst(pos.x, pos.y, tone, bull ? 24 : 16, bull ? 320 : 240);
      ring(pos.x, pos.y, t.r, t.r * 3.6, C.ice);
      floatText(pos.x, pos.y - 8, (bull ? 'BULLSEYE +' : '+') + pts, bull ? C.amber : C.ice);
      if (G.combo > 1) floatText(pos.x, pos.y - 36, '\u00d7' + G.combo + ' COMBO', C.pink);
      G.shake = Math.max(G.shake, 2.5 + G.combo * 1.2);
      Sfx.hit(G.combo);

      if (G.lvl.targets.every((x) => x.hit)) {
        G.proj = null;
        levelClear();
        return;
      }
    }
  }

  function stepFlight(dt) {
    const p = G.proj;
    if (!p) return;
    G.acc += dt;
    let guard = 0;
    while (G.acc >= HPHYS && guard++ < 16) {
      G.acc -= HPHYS;
      const ev = [];
      stepBody(p, G.lvl, HPHYS, ev);
      for (const e of ev) {
        if (e.type === 'bumper') {
          G.shake = Math.max(G.shake, 4.5);
          burst(e.x, e.y, C.cyan, 7, 200);
          Sfx.bumper();
        } else if (e.type === 'captured') {
          ring(e.x, e.y, 10, 70, C.violet);
          burst(e.x, e.y, C.violet, 18, 200);
          Sfx.captured();
          G.proj = null;
          endShot();
          return;
        }
      }
      checkTargetHits();
      if (G.state !== 'flight' || !G.proj) return;
    }

    G.trail.push({ x: p.x, y: p.y });
    if (G.trail.length > TRAIL_MAX) G.trail.shift();

    if (p.age > 5.5 || (p.age > 0.9 && Math.hypot(p.vx, p.vy) < 55)) endShot();
  }

  function updateGame(dt) {
    if (!G.lvl) return;
    if (G.banner > 0) G.banner -= dt;
    if (G.hintTime > 0) G.hintTime -= dt;
    updateTargets(dt);
    applyKeyAim(dt);
    if (G.state === 'flight') stepFlight(dt);
  }

  /* ================================ 10. render =========================== */

  const canvas = document.getElementById('game');
  const ctx = canvas.getContext('2d');
  let DPR = 1;
  let scale = 1;
  let offX = 0;
  let offY = 0;
  let viewW = W;
  let viewH = H;

  const bgCanvas = document.createElement('canvas');
  bgCanvas.width = W;
  bgCanvas.height = H;

  function paintBackground() {
    const g = bgCanvas.getContext('2d');
    const grad = g.createLinearGradient(0, 0, W * 0.6, H);
    grad.addColorStop(0, '#060a1c');
    grad.addColorStop(0.55, '#0a1130');
    grad.addColorStop(1, '#150a26');
    g.fillStyle = grad;
    g.fillRect(0, 0, W, H);

    const blobs = [
      [230, 130, 300, 'rgba(70,120,255,0.20)'],
      [740, 400, 330, 'rgba(180,60,220,0.16)'],
      [520, 60, 240, 'rgba(40,220,220,0.10)'],
      [900, 120, 200, 'rgba(255,180,80,0.07)'],
    ];
    for (const [x, y, r, col] of blobs) {
      const rg = g.createRadialGradient(x, y, 0, x, y, r);
      rg.addColorStop(0, col);
      rg.addColorStop(1, 'rgba(0,0,0,0)');
      g.fillStyle = rg;
      g.beginPath();
      g.arc(x, y, r, 0, TAU);
      g.fill();
    }

    // planet limb in the lower-left, behind the sling
    const planet = g.createRadialGradient(-140, 760, 120, -140, 760, 560);
    planet.addColorStop(0, 'rgba(40,70,150,0.55)');
    planet.addColorStop(0.7, 'rgba(20,30,80,0.32)');
    planet.addColorStop(1, 'rgba(10,15,45,0)');
    g.fillStyle = planet;
    g.beginPath();
    g.arc(-140, 760, 560, 0, TAU);
    g.fill();

    g.strokeStyle = 'rgba(120,180,255,0.18)';
    g.lineWidth = 1.5;
    g.beginPath();
    g.arc(-140, 760, 540, -0.75, 0.15);
    g.stroke();
  }
  paintBackground();

  const stars = [];
  for (let i = 0; i < 170; i++) {
    stars.push({
      x: Math.random() * W,
      y: Math.random() * H,
      z: 0.25 + Math.random() * 0.75,
      tw: Math.random() * TAU,
    });
  }

  function resize() {
    viewW = Math.max(320, window.innerWidth || W);
    viewH = Math.max(240, window.innerHeight || H);
    DPR = Math.min(2, window.devicePixelRatio || 1);
    canvas.width = Math.round(viewW * DPR);
    canvas.height = Math.round(viewH * DPR);
    canvas.style.width = viewW + 'px';
    canvas.style.height = viewH + 'px';
    scale = Math.min(viewW / W, viewH / H);
    offX = (viewW - W * scale) / 2;
    offY = (viewH - H * scale) / 2;
    ctx.setTransform(DPR, 0, 0, DPR, 0, 0);
  }

  function roundRect(x, y, w, h, r) {
    const rr = Math.min(r, w / 2, h / 2);
    ctx.beginPath();
    ctx.moveTo(x + rr, y);
    ctx.arcTo(x + w, y, x + w, y + h, rr);
    ctx.arcTo(x + w, y + h, x, y + h, rr);
    ctx.arcTo(x, y + h, x, y, rr);
    ctx.arcTo(x, y, x + w, y, rr);
    ctx.closePath();
  }

  function drawStars() {
    for (const s of stars) {
      const x = (s.x + G.time * s.z * 5) % W;
      const alpha = 0.18 + 0.6 * s.z * (0.6 + 0.4 * Math.sin(G.time * 1.7 + s.tw));
      const size = s.z * 1.9;
      ctx.fillStyle = `rgba(205,228,255,${alpha.toFixed(3)})`;
      ctx.fillRect(x, s.y, size, size);
    }
  }

  function drawFrameEdges() {
    ctx.save();
    ctx.strokeStyle = 'rgba(105,175,255,0.13)';
    ctx.lineWidth = 2;
    ctx.strokeRect(1, 1, W - 2, H - 2);
    ctx.strokeStyle = 'rgba(120,230,255,0.45)';
    ctx.lineWidth = 3;
    const L = 26;
    const corners = [
      [0, 0, 1, 1],
      [W, 0, -1, 1],
      [0, H, 1, -1],
      [W, H, -1, -1],
    ];
    for (const [x, y, sx, sy] of corners) {
      ctx.beginPath();
      ctx.moveTo(x + sx * 2, y + sy * L);
      ctx.lineTo(x + sx * 2, y + sy * 2);
      ctx.lineTo(x + sx * L, y + sy * 2);
      ctx.stroke();
    }
    ctx.restore();
  }

  function drawWells() {
    const t = G.time;
    for (const w of G.lvl.wells) {
      const rg = ctx.createRadialGradient(w.x, w.y, 4, w.x, w.y, w.r * 1.7);
      rg.addColorStop(0, 'rgba(6,0,22,0.92)');
      rg.addColorStop(0.42, 'rgba(80,24,150,0.34)');
      rg.addColorStop(1, 'rgba(80,24,150,0)');
      ctx.fillStyle = rg;
      ctx.beginPath();
      ctx.arc(w.x, w.y, w.r * 1.7, 0, TAU);
      ctx.fill();

      for (let i = 0; i < 3; i++) {
        const rr = w.core + 14 + i * 17;
        const start = t * w.spin * 0.9 + i * 1.7;
        ctx.beginPath();
        ctx.strokeStyle = `rgba(190,130,255,${(0.5 - i * 0.13).toFixed(2)})`;
        ctx.lineWidth = 1.6;
        ctx.arc(w.x, w.y, rr, start, start + 2.1);
        ctx.stroke();
      }

      ctx.beginPath();
      ctx.fillStyle = '#08000f';
      ctx.arc(w.x, w.y, w.core * 0.66, 0, TAU);
      ctx.fill();
      ctx.strokeStyle = 'rgba(205,155,255,0.9)';
      ctx.lineWidth = 2;
      ctx.stroke();
    }
  }

  function drawBumpers() {
    for (const b of G.lvl.bumpers) {
      const halo = ctx.createRadialGradient(b.x, b.y, b.r * 0.5, b.x, b.y, b.r * 2.3);
      halo.addColorStop(0, 'rgba(90,200,255,0.20)');
      halo.addColorStop(1, 'rgba(90,200,255,0)');
      ctx.fillStyle = halo;
      ctx.beginPath();
      ctx.arc(b.x, b.y, b.r * 2.3, 0, TAU);
      ctx.fill();

      ctx.save();
      ctx.translate(b.x, b.y);
      ctx.rotate(G.time * 0.25);
      ctx.beginPath();
      for (let i = 0; i < 6; i++) {
        const a = (i / 6) * TAU;
        const x = Math.cos(a) * b.r;
        const y = Math.sin(a) * b.r;
        if (i === 0) ctx.moveTo(x, y);
        else ctx.lineTo(x, y);
      }
      ctx.closePath();
      const g = ctx.createLinearGradient(-b.r, -b.r, b.r, b.r);
      g.addColorStop(0, 'rgba(62,84,126,0.95)');
      g.addColorStop(1, 'rgba(26,34,64,0.95)');
      ctx.fillStyle = g;
      ctx.fill();
      ctx.strokeStyle = 'rgba(120,220,255,0.6)';
      ctx.lineWidth = 2;
      ctx.stroke();
      ctx.restore();

      ctx.beginPath();
      ctx.arc(b.x, b.y, b.r * 0.4, 0, TAU);
      ctx.fillStyle = 'rgba(120,220,255,0.16)';
      ctx.fill();
    }
  }

  function drawTargets() {
    for (const t of G.lvl.targets) {
      if (t.hit) continue;
      const p = targetPos(t, G.time);
      const pulse = 0.5 + 0.5 * Math.sin(G.time * 3 + t.ph);
      const col =
        t.kind === 'static' ? C.cyan : t.kind === 'sway' ? C.violet : t.kind === 'orbit' ? C.amber : C.mint;
      ctx.save();
      ctx.translate(p.x, p.y);

      const halo = ctx.createRadialGradient(0, 0, t.r * 0.4, 0, 0, t.r * 2.4);
      halo.addColorStop(0, hexA(col, 0.18));
      halo.addColorStop(1, hexA(col, 0));
      ctx.fillStyle = halo;
      ctx.beginPath();
      ctx.arc(0, 0, t.r * 2.4, 0, TAU);
      ctx.fill();

      ctx.beginPath();
      ctx.arc(0, 0, t.r + 6 + pulse * 5, 0, TAU);
      ctx.strokeStyle = hexA(col, 0.16 + 0.14 * pulse);
      ctx.lineWidth = 1.5;
      ctx.stroke();

      ctx.beginPath();
      ctx.arc(0, 0, t.r, 0, TAU);
      ctx.fillStyle = hexA(col, 0.13);
      ctx.fill();
      ctx.strokeStyle = hexA(col, 0.92);
      ctx.lineWidth = 2.5;
      ctx.stroke();

      ctx.beginPath();
      ctx.arc(0, 0, t.r * 0.32 + pulse * 2, 0, TAU);
      ctx.fillStyle = col;
      ctx.fill();

      // little orbit tick marks on movers so their type reads at a glance
      if (t.kind !== 'static') {
        ctx.strokeStyle = hexA(col, 0.5);
        ctx.lineWidth = 1.5;
        for (let i = 0; i < 3; i++) {
          const a = G.time * 1.6 + (i / 3) * TAU;
          ctx.beginPath();
          ctx.moveTo(Math.cos(a) * (t.r + 9), Math.sin(a) * (t.r + 9));
          ctx.lineTo(Math.cos(a) * (t.r + 14), Math.sin(a) * (t.r + 14));
          ctx.stroke();
        }
      }
      ctx.restore();
    }
  }

  function aimBall() {
    const dir = { x: Math.cos(G.aim.angle), y: Math.sin(G.aim.angle) };
    const pull = G.aim.power * MAX_PULL;
    return { x: ANCHOR.x - dir.x * pull, y: ANCHOR.y - dir.y * pull, dir, pull };
  }

  function drawSlingshot() {
    const aiming = G.state === 'aim';
    const ball = aiming ? aimBall() : { x: ANCHOR.x - 2, y: ANCHOR.y - 12 };
    const tipL = { x: ANCHOR.x - 18, y: ANCHOR.y - 40 };
    const tipR = { x: ANCHOR.x + 18, y: ANCHOR.y - 40 };
    const knot = { x: ANCHOR.x, y: ANCHOR.y - 8 };
    const base = { x: ANCHOR.x, y: ANCHOR.y + 52 };

    // base glow pad
    ctx.beginPath();
    ctx.ellipse(ANCHOR.x, ANCHOR.y + 52, 34, 10, 0, 0, TAU);
    ctx.fillStyle = 'rgba(87,232,255,0.10)';
    ctx.fill();

    // bands behind the frame; slack when the pouch is empty
    const slack = aiming ? 8 : 14;
    ctx.lineCap = 'round';
    ctx.strokeStyle = aiming ? 'rgba(255,94,196,0.8)' : 'rgba(255,94,196,0.45)';
    ctx.lineWidth = aiming ? 4 : 3;
    for (const tip of [tipL, tipR]) {
      const midX = (tip.x + ball.x) / 2;
      const midY = (tip.y + ball.y) / 2 + slack;
      ctx.beginPath();
      ctx.moveTo(tip.x, tip.y);
      ctx.quadraticCurveTo(midX, midY, ball.x, ball.y);
      ctx.stroke();
    }

    // frame
    ctx.strokeStyle = 'rgba(150,220,255,0.9)';
    ctx.lineWidth = 7;
    ctx.beginPath();
    ctx.moveTo(base.x, base.y);
    ctx.lineTo(knot.x, knot.y);
    ctx.stroke();
    ctx.lineWidth = 6;
    ctx.beginPath();
    ctx.moveTo(tipL.x, tipL.y);
    ctx.lineTo(tipL.x + 3, ANCHOR.y - 22);
    ctx.lineTo(knot.x, knot.y);
    ctx.lineTo(tipR.x - 3, ANCHOR.y - 22);
    ctx.lineTo(tipR.x, tipR.y);
    ctx.stroke();
    ctx.strokeStyle = 'rgba(110,190,255,0.35)';
    ctx.lineWidth = 12;
    ctx.beginPath();
    ctx.moveTo(base.x, base.y - 6);
    ctx.lineTo(knot.x, knot.y + 6);
    ctx.stroke();

    // knot + pulling puck
    ctx.beginPath();
    ctx.arc(knot.x, knot.y, 6, 0, TAU);
    ctx.fillStyle = 'rgba(150,240,255,0.95)';
    ctx.fill();

    if (aiming) {
      const glow = ctx.createRadialGradient(ball.x, ball.y, 0, ball.x, ball.y, 28);
      glow.addColorStop(0, 'rgba(180,250,255,0.55)');
      glow.addColorStop(1, 'rgba(120,220,255,0)');
      ctx.fillStyle = glow;
      ctx.beginPath();
      ctx.arc(ball.x, ball.y, 28, 0, TAU);
      ctx.fill();
      ctx.beginPath();
      ctx.arc(ball.x, ball.y, 8.5, 0, TAU);
      ctx.fillStyle = '#eafcff';
      ctx.fill();
      ctx.strokeStyle = 'rgba(120,230,255,0.9)';
      ctx.lineWidth = 2;
      ctx.stroke();
    } else {
      // empty pouch, waiting for the next orb
      ctx.beginPath();
      ctx.arc(ball.x, ball.y, 5, 0, TAU);
      ctx.fillStyle = 'rgba(120,200,255,0.35)';
      ctx.fill();
    }
    ctx.lineCap = 'butt';
  }

  function simulatePreview(dir, power) {
    const lvl = G.lvl;
    if (!lvl) return { pts: [], end: null };
    const b = {
      x: ANCHOR.x + dir.x * 22,
      y: ANCHOR.y + dir.y * 22,
      vx: dir.x * power * MAX_SPEED,
      vy: dir.y * power * MAX_SPEED,
      r: PROJ_R,
      age: 0,
    };
    const pts = [];
    let end = null;
    let lastX = b.x;
    let lastY = b.y;
    for (let i = 0; i < 300; i++) {
      stepBody(b, lvl, HPHYS, null);
      // space the dots by distance so fast stretches still read as a path
      if (Math.hypot(b.x - lastX, b.y - lastY) >= 13) {
        pts.push({ x: b.x, y: b.y });
        lastX = b.x;
        lastY = b.y;
      }
      let stop = b.age >= 2.15;
      if (!stop) {
        for (const t of lvl.targets) {
          if (t.hit) continue;
          const p = targetPos(t, G.time + b.age);
          if (Math.hypot(p.x - b.x, p.y - b.y) < t.r + TARGET_GRACE) {
            stop = true;
            end = { x: p.x, y: p.y };
            break;
          }
        }
      }
      if (stop) break;
    }
    return { pts, end };
  }

  function drawAim() {
    const ball = aimBall();
    const { pts, end } = simulatePreview(ball.dir, G.aim.power);

    for (let i = 0; i < pts.length; i++) {
      const k = i / pts.length;
      const alpha = 0.85 * (1 - k * 0.85);
      ctx.beginPath();
      ctx.arc(pts[i].x, pts[i].y, 3.6 - 1.8 * k, 0, TAU);
      ctx.fillStyle = `rgba(150,246,255,${alpha.toFixed(3)})`;
      ctx.fill();
    }

    // pull-back line + power tick
    ctx.save();
    ctx.setLineDash([4, 7]);
    ctx.strokeStyle = 'rgba(255,122,217,0.4)';
    ctx.lineWidth = 1.5;
    ctx.beginPath();
    ctx.moveTo(ANCHOR.x, ANCHOR.y - 4);
    ctx.lineTo(ball.x, ball.y);
    ctx.stroke();
    ctx.restore();

    if (end) {
      const pulse = 0.5 + 0.5 * Math.sin(G.time * 8);
      ctx.beginPath();
      ctx.arc(end.x, end.y, 12 + pulse * 3, 0, TAU);
      ctx.strokeStyle = 'rgba(255,255,255,0.75)';
      ctx.lineWidth = 2;
      ctx.stroke();
      ctx.beginPath();
      ctx.arc(end.x, end.y, 2.5, 0, TAU);
      ctx.fillStyle = '#fff';
      ctx.fill();
    }
  }

  function drawFlight() {
    const p = G.proj;
    if (!p) return;

    const tr = G.trail;
    ctx.lineCap = 'round';
    // soft outer glow, then a bright core — reads as a comet, not a stick
    for (let pass = 0; pass < 2; pass++) {
      for (let i = 1; i < tr.length; i++) {
        const k = i / tr.length;
        if (pass === 0) {
          ctx.strokeStyle = `rgba(70,190,255,${(0.09 * k * k).toFixed(3)})`;
          ctx.lineWidth = (1 + 7 * k) * 2.6;
        } else {
          ctx.strokeStyle = `rgba(205,252,255,${(0.55 * k * k).toFixed(3)})`;
          ctx.lineWidth = 0.8 + 4 * k;
        }
        ctx.beginPath();
        ctx.moveTo(tr[i - 1].x, tr[i - 1].y);
        ctx.lineTo(tr[i].x, tr[i].y);
        ctx.stroke();
      }
    }
    ctx.lineCap = 'butt';
    // shed embers behind the orb
    for (let i = 0; i < tr.length; i += 6) {
      const pt = tr[i];
      const k = i / tr.length;
      ctx.beginPath();
      ctx.arc(pt.x, pt.y, 4 * k + 1, 0, TAU);
      ctx.fillStyle = `rgba(120,235,255,${(0.1 * k).toFixed(3)})`;
      ctx.fill();
    }
    const glow = ctx.createRadialGradient(p.x, p.y, 0, p.x, p.y, 24);
    glow.addColorStop(0, 'rgba(200,255,255,0.8)');
    glow.addColorStop(1, 'rgba(120,220,255,0)');
    ctx.fillStyle = glow;
    ctx.beginPath();
    ctx.arc(p.x, p.y, 24, 0, TAU);
    ctx.fill();
    ctx.beginPath();
    ctx.arc(p.x, p.y, 8, 0, TAU);
    ctx.fillStyle = '#f2ffff';
    ctx.fill();
  }

  function drawFx() {
    for (const r of G.rings) {
      ctx.beginPath();
      ctx.arc(r.x, r.y, r.r, 0, TAU);
      ctx.strokeStyle = hexA(r.color, Math.max(0, r.life) * 0.55);
      ctx.lineWidth = 3;
      ctx.stroke();
    }
    for (const p of G.particles) {
      const a = clamp(p.life / 0.6, 0, 1);
      ctx.fillStyle = hexA(p.color, a);
      ctx.fillRect(p.x - p.size / 2, p.y - p.size / 2, p.size, p.size);
    }
    ctx.textAlign = 'center';
    for (const f of G.floats) {
      const a = clamp(f.life / f.max, 0, 1);
      ctx.font = '800 15px ui-monospace, SFMono-Regular, Menlo, monospace';
      ctx.fillStyle = hexA(f.color, a);
      ctx.fillText(f.text, f.x, f.y);
    }
  }

  const vignetteCanvas = document.createElement('canvas');
  vignetteCanvas.width = W;
  vignetteCanvas.height = H;
  (function paintVignette() {
    const g = vignetteCanvas.getContext('2d');
    const rg = g.createRadialGradient(W / 2, H / 2, H * 0.35, W / 2, H / 2, H * 0.95);
    rg.addColorStop(0, 'rgba(0,0,0,0)');
    rg.addColorStop(1, 'rgba(0,0,0,0.55)');
    g.fillStyle = rg;
    g.fillRect(0, 0, W, H);
  })();

  function drawVignette() {
    ctx.drawImage(vignetteCanvas, 0, 0, W, H);
  }

  function diamond(x, y, r, fill, stroke) {
    ctx.beginPath();
    ctx.moveTo(x, y - r);
    ctx.lineTo(x + r, y);
    ctx.lineTo(x, y + r);
    ctx.lineTo(x - r, y);
    ctx.closePath();
    if (fill) {
      ctx.fillStyle = fill;
      ctx.fill();
    }
    if (stroke) {
      ctx.strokeStyle = stroke;
      ctx.lineWidth = 1.5;
      ctx.stroke();
    }
  }

  function drawHud() {
    if (G.state === 'title' || !G.lvl) return;

    ctx.textAlign = 'left';
    ctx.font = '600 12px ui-monospace, SFMono-Regular, Menlo, monospace';
    ctx.fillStyle = C.dim;
    ctx.fillText('SCORE', 30, 34);
    ctx.font = '800 30px ui-monospace, SFMono-Regular, Menlo, monospace';
    ctx.fillStyle = C.text;
    ctx.fillText(String(G.score), 30, 66);
    ctx.font = '600 11px ui-monospace, SFMono-Regular, Menlo, monospace';
    ctx.fillStyle = C.faint;
    ctx.fillText('BEST ' + G.best, 30, 86);

    ctx.textAlign = 'center';
    ctx.font = '700 12px ui-monospace, SFMono-Regular, Menlo, monospace';
    ctx.fillStyle = 'rgba(140,255,230,0.85)';
    ctx.fillText('LEVEL ' + G.level, W / 2, 30);
    ctx.font = '800 19px ui-monospace, SFMono-Regular, Menlo, monospace';
    ctx.fillStyle = '#dceeff';
    ctx.fillText(G.lvl.name, W / 2, 54);

    const ts = G.lvl.targets;
    const spacing = 15;
    const startX = W / 2 - ((ts.length - 1) * spacing) / 2;
    for (let i = 0; i < ts.length; i++) {
      const alive = !ts[i].hit;
      diamond(startX + i * spacing, 70, 4.5, alive ? C.ice : 'rgba(120,150,200,0.22)', alive ? null : 'rgba(120,150,200,0.3)');
    }

    ctx.textAlign = 'right';
    ctx.font = '600 12px ui-monospace, SFMono-Regular, Menlo, monospace';
    ctx.fillStyle = C.dim;
    ctx.fillText('SHOTS', W - 30, 34);
    for (let i = 0; i < G.lvl.shots; i++) {
      const x = W - 36 - i * 15;
      const on = i < G.shotsLeft;
      ctx.beginPath();
      ctx.arc(x, 54, 5, 0, TAU);
      ctx.fillStyle = on ? C.mint : 'rgba(120,150,200,0.18)';
      ctx.fill();
      if (on) {
        ctx.strokeStyle = 'rgba(157,255,110,0.55)';
        ctx.lineWidth = 1.5;
        ctx.stroke();
      }
    }

    drawMuteButton();

    if (G.combo > 1 && G.state === 'flight') {
      ctx.textAlign = 'center';
      ctx.font = '800 18px ui-monospace, SFMono-Regular, Menlo, monospace';
      ctx.fillStyle = C.pink;
      ctx.fillText('\u00d7' + G.combo + ' COMBO', W / 2, 104);
    }

    if (G.banner > 0) {
      const a = clamp(G.banner, 0, 1) * clamp((2.0 - G.banner) * 3, 0, 1);
      ctx.globalAlpha = a;
      ctx.textAlign = 'center';
      ctx.save();
      ctx.shadowColor = 'rgba(4,8,20,0.9)';
      ctx.shadowBlur = 14;
      ctx.font = '800 21px ui-monospace, SFMono-Regular, Menlo, monospace';
      ctx.fillStyle = '#eafcff';
      ctx.fillText(G.bannerText, W / 2, 196);
      ctx.font = '600 11px ui-monospace, SFMono-Regular, Menlo, monospace';
      ctx.fillStyle = 'rgba(150,255,235,0.9)';
      ctx.fillText(G.bannerSub, W / 2, 216);
      ctx.restore();
      ctx.globalAlpha = 1;
    }

    if (G.hintTime > 0 && G.state === 'aim') {
      const a = clamp(G.hintTime, 0, 1) * 0.9;
      ctx.globalAlpha = a;
      ctx.textAlign = 'center';
      ctx.font = '600 12px ui-monospace, SFMono-Regular, Menlo, monospace';
      ctx.fillStyle = 'rgba(185,205,240,0.95)';
      ctx.fillText(
        isCoarse
          ? 'DRAG ANYWHERE TO AIM · RELEASE TO FIRE'
          : 'DRAG TO AIM · \u2190\u2192 AIM  \u2191\u2193 POWER · SPACE FIRE',
        W / 2,
        H - 24
      );
      ctx.globalAlpha = 1;
    }
  }

  function drawMuteButton() {
    const s = 30;
    const x = W - 30 - s;
    const y = 66;
    roundRect(x, y, s, s, 8);
    ctx.fillStyle = 'rgba(120,150,220,0.12)';
    ctx.fill();
    ctx.strokeStyle = 'rgba(140,170,230,0.35)';
    ctx.lineWidth = 1.5;
    ctx.stroke();

    ctx.save();
    ctx.translate(x + s / 2, y + s / 2);
    ctx.beginPath();
    ctx.moveTo(-8, -3);
    ctx.lineTo(-3, -3);
    ctx.lineTo(2, -8);
    ctx.lineTo(2, 8);
    ctx.lineTo(-3, 3);
    ctx.lineTo(-8, 3);
    ctx.closePath();
    ctx.fillStyle = Sfx.isMuted() ? 'rgba(150,170,205,0.55)' : C.ice;
    ctx.fill();
    if (Sfx.isMuted()) {
      ctx.strokeStyle = C.pink;
      ctx.lineWidth = 2;
      ctx.beginPath();
      ctx.moveTo(-10, -9);
      ctx.lineTo(10, 9);
      ctx.stroke();
    } else {
      ctx.strokeStyle = 'rgba(157,243,255,0.8)';
      ctx.lineWidth = 1.6;
      ctx.beginPath();
      ctx.arc(4, 0, 6, -0.7, 0.7);
      ctx.stroke();
      ctx.beginPath();
      ctx.arc(4, 0, 10, -0.7, 0.7);
      ctx.stroke();
    }
    ctx.restore();
    G.buttons.push({ x, y, w: s, h: s, action: () => Sfx.toggleMute() });
  }

  function isHover(x, y, w, h) {
    const p = G.pointer;
    return p.inside && p.x >= x && p.x <= x + w && p.y >= y && p.y <= y + h;
  }

  function drawButton(opts) {
    const { x, y, w, h, label, action, primary = false } = opts;
    const hover = isHover(x, y, w, h);
    roundRect(x, y, w, h, 10);
    ctx.fillStyle = primary
      ? hover
        ? 'rgba(87,232,255,0.3)'
        : 'rgba(87,232,255,0.16)'
      : hover
      ? 'rgba(140,170,235,0.2)'
      : 'rgba(120,150,220,0.1)';
    ctx.fill();
    ctx.strokeStyle = primary ? 'rgba(120,240,255,0.9)' : 'rgba(150,180,235,0.45)';
    ctx.lineWidth = 2;
    ctx.stroke();
    ctx.fillStyle = primary ? '#d6fbff' : '#c6d7f5';
    ctx.font = '800 16px ui-monospace, SFMono-Regular, Menlo, monospace';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillText(label, x + w / 2, y + h / 2 + 1);
    ctx.textBaseline = 'alphabetic';
    G.buttons.push({ x, y, w, h, action });
  }

  function drawPanel(opts) {
    const { title, subtitle, lines = [], buttons = [], accent = C.cyan } = opts;
    ctx.fillStyle = 'rgba(3,5,14,0.7)';
    ctx.fillRect(0, 0, W, H);

    const w = 560;
    const h = 104 + (subtitle ? 30 : 0) + lines.length * 30 + buttons.length * 58 + 34;
    const x = (W - w) / 2;
    const y = (H - h) / 2;

    roundRect(x, y, w, h, 20);
    ctx.fillStyle = 'rgba(9,14,34,0.96)';
    ctx.fill();
    ctx.strokeStyle = hexA(accent, 0.55);
    ctx.lineWidth = 2;
    ctx.stroke();
    roundRect(x + 2, y + 2, w - 4, 4, 2);
    ctx.fillStyle = hexA(accent, 0.85);
    ctx.fill();

    ctx.textAlign = 'center';
    ctx.font = '800 27px ui-monospace, SFMono-Regular, Menlo, monospace';
    ctx.fillStyle = '#eafcff';
    ctx.fillText(title, W / 2, y + 58);

    let ly = y + 90;
    if (subtitle) {
      ctx.font = '600 13px ui-monospace, SFMono-Regular, Menlo, monospace';
      ctx.fillStyle = 'rgba(160,190,230,0.85)';
      ctx.fillText(subtitle, W / 2, ly);
      ly += 30;
    }

    for (const [label, value] of lines) {
      ctx.textAlign = 'left';
      ctx.font = '600 15px ui-monospace, SFMono-Regular, Menlo, monospace';
      ctx.fillStyle = 'rgba(190,212,248,0.88)';
      ctx.fillText(label, x + 44, ly);
      if (value) {
        ctx.textAlign = 'right';
        ctx.font = '800 15px ui-monospace, SFMono-Regular, Menlo, monospace';
        ctx.fillStyle = C.ice;
        ctx.fillText(value, x + w - 44, ly);
      }
      ly += 30;
    }

    let by = y + h - 24 - buttons.length * 58;
    for (const b of buttons) {
      drawButton({
        x: x + 90,
        y: by,
        w: w - 180,
        h: 44,
        label: b.label,
        action: b.action,
        primary: b.primary,
      });
      by += 58;
    }
  }

  function drawTitle() {
    // decorative orbit rings behind the logo
    const cx = W / 2;
    const cy = 512;
    ctx.save();
    ctx.translate(cx, cy);
    for (let i = 0; i < 2; i++) {
      ctx.beginPath();
      ctx.ellipse(0, 0, 330 - i * 62, 52 - i * 13, -0.06 + i * 0.04, 0, TAU);
      ctx.strokeStyle = `rgba(120,200,255,${0.09 + i * 0.04})`;
      ctx.lineWidth = 1.4;
      ctx.stroke();
    }
    const a = G.time * 0.7;
    ctx.beginPath();
    ctx.arc(Math.cos(a) * 330, Math.sin(a) * 52, 3, 0, TAU);
    ctx.fillStyle = C.cyan;
    ctx.fill();
    ctx.restore();

    ctx.textAlign = 'center';
    ctx.save();
    ctx.shadowColor = 'rgba(87,232,255,0.65)';
    ctx.shadowBlur = 26;
    ctx.font = '900 60px ui-monospace, SFMono-Regular, Menlo, monospace';
    ctx.fillStyle = '#f2feff';
    ctx.fillText('SLINGSHOT', W / 2, 176);
    ctx.restore();

    ctx.font = '800 22px ui-monospace, SFMono-Regular, Menlo, monospace';
    ctx.fillStyle = 'rgba(150,255,235,0.92)';
    ctx.fillText('S  O  L  A  R', W / 2, 210);

    ctx.font = '600 13px ui-monospace, SFMono-Regular, Menlo, monospace';
    ctx.fillStyle = 'rgba(170,195,235,0.85)';
    ctx.fillText('drag · sling · ricochet', W / 2, 244);

    drawButton({
      x: W / 2 - 130,
      y: 286,
      w: 260,
      h: 52,
      label: 'PLAY',
      primary: true,
      action: () => {
        Sfx.click();
        startGame();
      },
    });

    ctx.font = '600 11px ui-monospace, SFMono-Regular, Menlo, monospace';
    ctx.fillStyle = 'rgba(150,175,215,0.75)';
    ctx.fillText('or press SPACE / ENTER', W / 2, 358);

    if (G.best > 0) {
      ctx.font = '700 11px ui-monospace, SFMono-Regular, Menlo, monospace';
      ctx.fillStyle = C.amber;
      ctx.fillText('BEST SCORE ' + G.best, W / 2, 372);
    }

    const boxW = 620;
    const bx = W / 2 - boxW / 2;
    const by = 384;
    roundRect(bx, by, boxW, 106, 14);
    ctx.fillStyle = 'rgba(12,20,45,0.75)';
    ctx.fill();
    ctx.strokeStyle = 'rgba(120,170,240,0.28)';
    ctx.lineWidth = 1.5;
    ctx.stroke();

    const rows = [
      ['TOUCH / MOUSE', 'drag anywhere to pull the sling · release to fire'],
      ['KEYBOARD', '\u2190\u2192 aim · \u2191\u2193 power · SPACE fire · P pause · R retry'],
      ['SCORING', 'chain hits in one shot for \u00d72 \u00d73 \u00d74 multipliers'],
    ];
    let ry = by + 30;
    for (const [k, v] of rows) {
      ctx.textAlign = 'left';
      ctx.font = '800 11px ui-monospace, SFMono-Regular, Menlo, monospace';
      ctx.fillStyle = 'rgba(140,255,230,0.9)';
      ctx.fillText(k, bx + 26, ry);
      ctx.textAlign = 'right';
      ctx.font = '600 12px ui-monospace, SFMono-Regular, Menlo, monospace';
      ctx.fillStyle = 'rgba(175,198,238,0.9)';
      ctx.fillText(v, bx + boxW - 26, ry);
      ry += 30;
    }

    drawMuteButton();
  }

  let portraitDismissed = false;
  function portraitBlocked() {
    return !portraitDismissed && viewH > viewW * 1.12;
  }

  // The rotate gate lives in screen space so it stays legible on a phone,
  // unlike the fixed-aspect playfield.
  const screenButtons = [];

  function drawPortraitGate() {
    const vw = viewW;
    const vh = viewH;
    ctx.fillStyle = 'rgba(3,5,14,0.93)';
    ctx.fillRect(0, 0, vw, vh);

    const scaleUi = clamp(Math.min(vw, vh) / 420, 0.75, 1.6);
    const w = Math.min(560, vw - 36);
    const h = 210 * scaleUi;
    const x = (vw - w) / 2;
    const y = (vh - h) / 2;

    // tumbling phone glyph
    ctx.save();
    ctx.translate(vw / 2, y - 56 * scaleUi);
    ctx.rotate(Math.sin(G.time * 1.5) * 0.55 + Math.PI / 2);
    roundRect(-20 * scaleUi, -34 * scaleUi, 40 * scaleUi, 68 * scaleUi, 8 * scaleUi);
    ctx.strokeStyle = 'rgba(157,243,255,0.9)';
    ctx.lineWidth = 3;
    ctx.stroke();
    ctx.beginPath();
    ctx.moveTo(-8 * scaleUi, 24 * scaleUi);
    ctx.lineTo(8 * scaleUi, 24 * scaleUi);
    ctx.stroke();
    ctx.restore();

    roundRect(x, y, w, h, 16);
    ctx.fillStyle = 'rgba(9,14,34,0.98)';
    ctx.fill();
    ctx.strokeStyle = hexA(C.amber, 0.7);
    ctx.lineWidth = 2;
    ctx.stroke();
    roundRect(x + 2, y + 2, w - 4, 4, 2);
    ctx.fillStyle = C.amber;
    ctx.fill();

    ctx.textAlign = 'center';
    ctx.font = `800 ${Math.round(24 * scaleUi)}px ui-monospace, SFMono-Regular, Menlo, monospace`;
    ctx.fillStyle = '#eafcff';
    ctx.fillText('ROTATE YOUR DEVICE', vw / 2, y + 58 * scaleUi);
    ctx.font = `600 ${Math.round(13 * scaleUi)}px ui-monospace, SFMono-Regular, Menlo, monospace`;
    ctx.fillStyle = 'rgba(170,196,235,0.9)';
    ctx.fillText('Slingshot Solar is built for landscape.', vw / 2, y + 88 * scaleUi);

    const bw = Math.min(w - 48, 320 * scaleUi);
    const bh = 46 * scaleUi;
    const bx = (vw - bw) / 2;
    const by = y + h - bh - 24 * scaleUi;
    const hover = isHover(bx, by, bw, bh);
    roundRect(bx, by, bw, bh, 10);
    ctx.fillStyle = hover ? 'rgba(87,232,255,0.3)' : 'rgba(87,232,255,0.16)';
    ctx.fill();
    ctx.strokeStyle = 'rgba(120,240,255,0.9)';
    ctx.lineWidth = 2;
    ctx.stroke();
    ctx.font = `800 ${Math.round(15 * scaleUi)}px ui-monospace, SFMono-Regular, Menlo, monospace`;
    ctx.fillStyle = '#d6fbff';
    ctx.textBaseline = 'middle';
    ctx.fillText('PLAY IN PORTRAIT ANYWAY', vw / 2, by + bh / 2 + 1);
    ctx.textBaseline = 'alphabetic';

    screenButtons.push({
      x: bx,
      y: by,
      w: bw,
      h: bh,
      action: () => {
        portraitDismissed = true;
        Sfx.click();
        resize();
      },
    });
  }

  function drawOverlay() {
    if (G.state === 'title') {
      drawTitle();
      return;
    }
    if (G.state === 'paused') {
      drawPanel({
        title: 'PAUSED',
        subtitle: 'Take a breath',
        buttons: [
          { label: 'RESUME', primary: true, action: resumeGame },
          { label: 'RESTART LEVEL', action: retryLevel },
        ],
      });
      return;
    }
    if (G.state === 'clear' && G.panel) {
      drawPanel({
        title: G.panel.title,
        subtitle: G.panel.subtitle,
        lines: G.panel.lines,
        accent: C.mint,
        buttons: [
          {
            label: G.level >= 12 ? 'NEXT: ENDLESS \u25b8' : 'NEXT LEVEL \u25b8',
            primary: true,
            action: nextLevel,
          },
        ],
      });
      return;
    }
    if (G.state === 'fail' && G.panel) {
      drawPanel({
        title: G.panel.title,
        subtitle: G.panel.subtitle,
        accent: C.pink,
        buttons: [{ label: 'RETRY LEVEL', primary: true, action: retryLevel }],
      });
      return;
    }
  }

  function render() {
    G.buttons.length = 0;
    screenButtons.length = 0;
    ctx.setTransform(DPR, 0, 0, DPR, 0, 0);
    ctx.fillStyle = '#04050c';
    ctx.fillRect(0, 0, viewW, viewH);

    const shakeX = G.shake ? (Math.random() - 0.5) * G.shake : 0;
    const shakeY = G.shake ? (Math.random() - 0.5) * G.shake : 0;

    ctx.save();
    ctx.translate(offX + shakeX * scale, offY + shakeY * scale);
    ctx.scale(scale, scale);
    ctx.beginPath();
    ctx.rect(-2, -2, W + 4, H + 4);
    ctx.clip();

    ctx.drawImage(bgCanvas, 0, 0, W, H);
    drawStars();

    if (G.lvl && G.state !== 'title') {
      drawWells();
      drawBumpers();
      drawTargets();
      drawSlingshot();
      if (G.state === 'aim') drawAim();
      if (G.state === 'flight') drawFlight();
    }

    drawFx();
    drawFrameEdges();
    drawVignette();
    drawHud();
    if (!portraitBlocked()) drawOverlay();

    ctx.restore();

    if (portraitBlocked()) {
      ctx.setTransform(DPR, 0, 0, DPR, 0, 0);
      drawPortraitGate();
    }
  }

  /* ================================ 11. input =========================== */

  function toWorld(e) {
    const rect = canvas.getBoundingClientRect();
    return {
      x: (e.clientX - rect.left - offX) / scale,
      y: (e.clientY - rect.top - offY) / scale,
    };
  }

  function updateAimFromPointer(p) {
    const dx = ANCHOR.x - p.x;
    const dy = ANCHOR.y - p.y;
    const d = Math.hypot(dx, dy);
    if (d < 3) return;

    // The pull vector is the launch direction, but the sling only faces
    // right. Mirror leftward pulls into the right hemisphere so the whole
    // drag space maps continuously instead of snapping to vertical.
    let ang = Math.atan2(dy, dx);
    if (dx < 0) ang = Math.PI - ang;
    if (ang > Math.PI) ang -= TAU;
    if (ang < -Math.PI) ang += TAU;

    G.aim.angle = clamp(ang, MIN_ANGLE, MAX_ANGLE);
    G.aim.power = clamp(d / MAX_PULL, 0.12, 1);
    G.inputMode = 'pointer';
  }

  function onPointerDown(e) {
    Sfx.unlock();
    const rect = canvas.getBoundingClientRect();
    const cx = e.clientX - rect.left;
    const cy = e.clientY - rect.top;
    for (let i = screenButtons.length - 1; i >= 0; i--) {
      const b = screenButtons[i];
      if (cx >= b.x && cx <= b.x + b.w && cy >= b.y && cy <= b.y + b.h) {
        b.action();
        return;
      }
    }
    const p = toWorld(e);
    G.pointer.x = p.x;
    G.pointer.y = p.y;
    G.pointer.inside = p.x >= 0 && p.x <= W && p.y >= 0 && p.y <= H;

    for (let i = G.buttons.length - 1; i >= 0; i--) {
      const b = G.buttons[i];
      if (p.x >= b.x && p.x <= b.x + b.w && p.y >= b.y && p.y <= b.y + b.h) {
        b.action();
        return;
      }
    }

    if (portraitBlocked()) return;

    if (G.state === 'aim') {
      G.pointer.down = true;
      G.pointer.id = e.pointerId;
      G.pointer.startX = p.x;
      G.pointer.startY = p.y;
      G.pointer.moved = false;
      try {
        canvas.setPointerCapture(e.pointerId);
      } catch (err) {
        /* not supported — window listeners cover us */
      }
      updateAimFromPointer(p);
    }
  }

  function onPointerMove(e) {
    const p = toWorld(e);
    G.pointer.x = p.x;
    G.pointer.y = p.y;
    G.pointer.inside = p.x >= 0 && p.x <= W && p.y >= 0 && p.y <= H;
    if (G.pointer.down && G.state === 'aim') {
      if (Math.hypot(p.x - G.pointer.startX, p.y - G.pointer.startY) > 12) G.pointer.moved = true;
      updateAimFromPointer(p);
    }
  }

  function onPointerUp(e) {
    if (!G.pointer.down) return;
    G.pointer.down = false;
    const p = toWorld(e);
    G.pointer.x = p.x;
    G.pointer.y = p.y;
    if (G.state === 'aim') {
      updateAimFromPointer(p);
      const dragged = G.pointer.moved || Math.hypot(p.x - G.pointer.startX, p.y - G.pointer.startY) > 12;
      if (dragged && G.aim.power >= 0.15) fire();
    }
  }

  function onKeyDown(e) {
    const k = String(e.key || '').toLowerCase();
    if (['arrowleft', 'arrowright', 'arrowup', 'arrowdown', ' ', 'spacebar', 'enter'].includes(k)) {
      e.preventDefault();
    }
    Sfx.unlock();

    if (k === 'm') {
      Sfx.toggleMute();
      return;
    }

    if (G.state === 'title') {
      if (k === ' ' || k === 'spacebar' || k === 'enter') {
        Sfx.click();
        startGame();
      }
      return;
    }

    if (k === 'p' || k === 'escape') {
      if (G.state === 'paused') resumeGame();
      else pauseGame();
      return;
    }
    if (G.state === 'paused') return;

    if (G.state === 'clear') {
      if (k === ' ' || k === 'spacebar' || k === 'enter') nextLevel();
      return;
    }
    if (G.state === 'fail') {
      if (k === ' ' || k === 'spacebar' || k === 'enter' || k === 'r') retryLevel();
      return;
    }

    if (k === 'r') {
      retryLevel();
      return;
    }
    if (k === ' ' || k === 'spacebar' || k === 'enter') {
      if (G.state === 'aim') fire();
      return;
    }

    if (['arrowleft', 'arrowright', 'arrowup', 'arrowdown', 'a', 'd', 'w', 's'].includes(k)) {
      G.keys.add(k);
    }
  }

  function onKeyUp(e) {
    G.keys.delete(e.key.toLowerCase());
  }

  canvas.addEventListener('pointerdown', onPointerDown);
  window.addEventListener('pointermove', onPointerMove, { passive: true });
  window.addEventListener('pointerup', onPointerUp);
  window.addEventListener('pointercancel', onPointerUp);
  window.addEventListener('keydown', onKeyDown);
  window.addEventListener('keyup', onKeyUp);
  window.addEventListener('resize', resize);
  window.addEventListener('orientationchange', () => setTimeout(resize, 60));
  window.addEventListener('contextmenu', (e) => e.preventDefault());
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) pauseGame();
  });

  /* ================================= 12. loop =========================== */

  let last = 0;

  function frame(now) {
    if (!last) last = now;
    const dtRaw = (now - last) / 1000;
    last = now;

    if (G.state === 'paused') {
      render();
      window.requestAnimationFrame(frame);
      return;
    }

    const dt = clamp(dtRaw, 0.0005, 0.05);
    G.time += dt;

    if (G.state !== 'title') updateGame(dt);
    updateFx(dt);

    render();
    window.requestAnimationFrame(frame);
  }

  resize();
  Sfx.sync();
  window.requestAnimationFrame(frame);

  /* Debug handle: handy for poking at the game in the console. */
  window.__sling = {
    G,
    makeLevel,
    startLevel,
    startGame,
    simulatePreview,
    stepBody,
    fire,
    levelClear,
    levelFail,
    nextLevel,
    retryLevel,
    pauseGame,
    resumeGame,
    endShot,
    render,
    resize,
    config: { W, H, ANCHOR, MAX_PULL, MAX_SPEED, GRAV, PROJ_R, TARGET_GRACE, HPHYS },
  };
})();
