// The depth of the page. Every picture is a stack of layers standing in one 3D space; the scroll position moves the camera
// through it. Only transform and opacity change, one loop does all of it, and it sleeps as soon as nothing moves.
// Without this file, without JavaScript, or for whoever asked for less motion, the page is the plain one from the HTML.
(() => {
  const root = document.documentElement, $ = (s, e = document) => e.querySelector(s), $$ = (s, e = document) => [...e.querySelectorAll(s)];
  const quiet = matchMedia('(prefers-reduced-motion: reduce)'), ar = root.lang === 'ar', D = root.dir === 'rtl' ? -1 : 1;
  const url = p => (window.FILES && window.FILES[p]) || p, pic = n => url(`deep/${n}.webp`), own = n => pic(`${ar ? 'ar' : 'en'}-${n}`);
  const clamp = (v, a = 0, b = 1) => v < a ? a : v > b ? b : v;
  const make = (cls, to, tag = 'div') => { const e = document.createElement(tag); e.className = cls; if (to) to.append(e); return e; };

  // ---- a value that follows keys [[place, value], …]: smooth, never past a key, still at both ends (monotone cubic)
  function track(keys) {
    const n = keys.length, x = keys.map(k => k[0]), y = keys.map(k => k[1]), m = Array(n).fill(0); let at = 0;
    for (let i = 1; i < n - 1; i++) {
      const a = x[i] - x[i - 1], b = x[i + 1] - x[i], s = (y[i] - y[i - 1]) / a, t = (y[i + 1] - y[i]) / b;
      if (s * t > 0) { const u = 2 * b + a, w = b + 2 * a; m[i] = (u + w) / (u / s + w / t); }
    }
    return p => {
      if (n === 1 || p <= x[0]) return y[0]; if (p >= x[n - 1]) return y[n - 1];
      while (at > 0 && p < x[at]) at--; while (p >= x[at + 1]) at++;
      const h = x[at + 1] - x[at], t = (p - x[at]) / h, t2 = t * t, t3 = t2 * t;
      return (2 * t3 - 3 * t2 + 1) * y[at] + (t3 - 2 * t2 + t) * h * m[at] + (3 * t2 - 2 * t3) * y[at + 1] + (t3 - t2) * h * m[at + 1];
    };
  }
  const REST = { x: 0, y: 0, z: 0, s: 1, rx: 0, ry: 0, o: 1, d: 0, f: 0 };
  // poses [[place, {x, y, …}], …] to one track for each value that is named
  function tracks(poses) {
    const by = {};
    for (const [p, v] of poses) for (const k in v) (by[k] ||= []).push([p, v[k]]);
    const out = {}; for (const k in REST) out[k] = by[k] ? track(by[k]) : () => REST[k];
    return out;
  }
  const put = (e, t, o) => {
    const off = o < .004; if (e.off !== off) { e.off = off; e.style.visibility = off ? 'hidden' : 'visible'; }
    if (off) return; if (e.t !== t) e.style.transform = e.t = t;
    o = Math.round(o * 500) / 500; if (e.o !== o) e.style.opacity = e.o = o;
  };
  const n2 = v => Math.round(v * 100) / 100;

  // a soft shadow, painted once on a small canvas and only moved and stretched after that
  function shade(to, w, h, blur, op) {
    const e = make('l shade', to, 'canvas'), q = 4, W = e.width = (w + blur * 2) / q, H = e.height = (h + blur * 2) / q, g = e.getContext('2d'), i = blur * .35;
    g.shadowColor = `rgba(4,5,12,${op})`; g.shadowBlur = blur / q; g.shadowOffsetX = W * 3; g.fillStyle = '#000'; g.fillRect((blur + i) / q - W * 3, (blur + i) / q, (w - i * 2) / q, (h - i * 2) / q);
    e.style.width = W + 'px'; e.style.height = H + 'px'; return e;
  }
  // ---- one 3D space with its camera
  class Space {
    constructor(el, persp) { this.el = el; el.textContent = ''; this.cam = make('cam', el); this.layers = []; this.by = {}; this.persp = persp; this.p = NaN; this.todo = []; }
    // o: w, h in points; src or el; keys; soft: a blurred dark copy for the distance; on: the layer or layers its shadow falls on (0 = glass)
    add(name, o) {
      const l = { name, a: [.5, .5], K: this.K || 1.5, ...o }; const e = l.el = o.el || make('l', this.cam, 'img');
      if (o.el) { e.classList.add('l'); this.cam.append(e); }
      if (o.src) { e.alt = ''; e.decoding = 'async'; e.draggable = false; this.todo.push([e, o.src]); }
      const k = l.K; e.style.width = l.w * k + 'px'; e.style.height = l.h * k + 'px';
      if (o.soft) { l.softEl = make('l', this.cam, 'img'); l.softEl.alt = ''; this.todo.push([l.softEl, o.soft]); l.softEl.style.width = l.w + 48 + 'px'; l.softEl.style.height = l.h + 48 + 'px'; }
      if ('on' in o) for (const [key, blur, op] of [['near', 26, .6], ['far', 78, .62]]) l[key] = shade(this.cam, l.w, l.h, blur, op);
      this.layers.push(l); this.by[name] = l; return this;
    }
    load() { for (const [e, s] of this.todo) e.src = s; const all = this.todo.map(([e]) => e.decode().catch(() => 0)); this.todo = []; return Promise.all(all); }
    pose(cam, keys) { // the keys for this size of window
      this.c = tracks(cam); for (const l of this.layers) l.t = tracks(keys[l.name] || l.keys || [[0, {}]]); this.p = NaN;
    }
    draw(p, tx = 0, ty = 0) {
      if (p === this.p && tx === this.tx && ty === this.ty) return; this.p = p; this.tx = tx; this.ty = ty;
      const c = this.c, s = n2(c.s(p) * 100) / 100;
      this.cam.style.transform = `translate3d(${n2(c.x(p) * D)}px,${n2(c.y(p))}px,${n2(c.z(p))}px) rotateX(${n2(c.rx(p) + tx)}deg) rotateY(${n2(c.ry(p) * D + ty)}deg) scale3d(${s},${s},${s})`;
      for (const l of this.layers) { const t = l.t; l.vo = clamp(t.o(p)); l.vz = t.z(p); }
      for (const l of this.layers) {
        const t = l.t, o = l.vo, z = l.vz;
        if (!o && !l.vis) continue; l.vis = o > 0;
        const x = t.x(p) * D, y = t.y(p), sc = t.s(p), d = l.softEl ? clamp(t.d(p)) : 0, fx = l.flip ? D : 1;
        const turn = `rotateX(${n2(t.rx(p))}deg) rotateY(${n2(t.ry(p) * D)}deg)`, mid = `translate(${n2(-l.a[0] * 100)}%,${n2(-l.a[1] * 100)}%)`;
        const go = (zz, k, kx = 1) => `translate3d(${n2(x)}px,${n2(y)}px,${n2(zz)}px) ${turn} scale(${(k * kx).toFixed(4)},${k.toFixed(4)}) ${mid}`;
        put(l.el, go(z, sc / l.K, fx), o);
        if (l.softEl) put(l.softEl, go(z + .4, sc), o * clamp(d * 1.5));
        if (l.near) { // the higher a layer stands, the wider, softer and further its shadow
          // it falls on the glass, or on the windows below as far as they are there (one can stand in for the other)
          let glass = 2 + .1 * this.layers.indexOf(l), there = 0, high = 0; for (const n of l.on ? [].concat(l.on) : []) { const u = this.by[n]; if (u.vo) { there += u.vo; high += u.vo * u.vz; } }
          const base = Math.min(z - .4, there ? glass + (high / there + .9 - glass) * clamp(there) : glass), h = Math.max(0, z - base), gone = clamp(1 - (h - 240) / 240);
          const sh = (e, dx, dy, k, op) => put(e, `translate3d(${n2(x + dx * D)}px,${n2(y + dy)}px,${n2(base)}px) ${turn} scale(${(4 * sc * k).toFixed(4)}) translate(-50%,-50%)`, op);
          sh(l.near, h * .03, 3 + h * .12, 1, o * clamp(1 - h / 110)); sh(l.far, h * .08, 9 + h * .28, 1 + h / 1100, o * gone * clamp(.4 + h / 110));
        }
        if (l.draw) l.draw(t.f(p), p, l);
      }
    }
    on(v) { if (this.live !== v) { this.live = v; this.el.classList.toggle('on', v); } }
  }

  // ---- the hand: a few drawn positions of the same 3D hand, on a canvas
  function hand(name, n, w, h) {
    const el = document.createElement('canvas'); el.width = w; el.height = h; const g = el.getContext('2d'), im = []; let at = -1;
    const load = () => Promise.all(Array.from({ length: n }, (_, i) => { const e = im[i] = new Image(); e.src = pic(name + String(i).padStart(2, '0')); return e.decode().then(() => { e.ok = 1; }).catch(() => 0); })).then(() => { at = -1; });
    return { el, load, draw(f) { const i = clamp(Math.round(f * (n - 1)), 0, n - 1); if (i === at || !im[i] || !im[i].ok) return; at = i; g.clearRect(0, 0, w, h); g.drawImage(im[i], 0, 0, w, h); } };
  }

  // ---- the Mac: a slab with an edge, a glass, a wallpaper and a notch
  const PW = 800, PH = 499;
  function mac(sp, body = [], glass = []) { // when the slab is there, and when its picture is: inside the screen both make room for the light of the page
    const all = keys => keys.concat(glass), solid = keys => keys.concat(body);
    for (let i = 6; i > 0; i--) { const b = make('slab'); sp.add('b' + i, { el: b, w: PW + 24, h: PH + 24, K: 1, keys: solid([[0, { z: -2.6 * i }]]) }); }
    sp.add('bezel', { el: make('bezel'), w: PW + 22, h: PH + 22, K: 1.5, keys: solid([[0, { z: -.6 }]]) });
    const w = make('wall'); const im = make('', w, 'img'); im.alt = ''; sp.todo.push([im, pic('wall')]); sp.add('wall', { el: w, w: PW, h: PH, keys: all([[0, {}]]) });
    sp.add('dim', { el: make('dim'), w: PW, h: PH, K: 1, keys: [[0, { z: .5, o: 0 }]] });
    const run = make('edge'), spot = make('spot', run), sheen = make('sheen'), band = make('band', sheen);
    sp.add('edge', { el: run, w: PW + 4, h: 3, keys: [[0, { y: -PH / 2 - 10, z: .4 }]], draw: (f, p) => { spot.style.transform = `translateX(${n2((18 + 62 * (.5 - .5 * Math.cos(p * 1.7))) * D)}%)`; } });
    sp.add('sheen', { el: sheen, w: PW, h: PH, K: .5, keys: all([[0, { z: 1 }]]), draw: (f, p) => { band.style.transform = `translateX(${n2((-70 + ((p * 46 + 40) % 190)) * D)}%)`; } });
    sp.add('notch', { el: make('notch'), w: 150, h: 26, keys: all([[0, { y: -PH / 2 + 13, z: 1.2 }]]) });
  }
  const top = h => -PH / 2 + h / 2, R = [50 / 190, 50 / 110], G = [.5, 61 / 92];
  const win = (sp, n, w, h, o = {}) => sp.add(n, { src: own(n), w, h, on: 0, ...o });

  // ---- first world: the door into the page, the voice, the hand
  function worldA(pin) {
    const sp = new Space($('.scene', pin)); sp.K = 1.6; sp.add('glow', { el: make('glow'), w: 900, h: 620, K: .4, keys: [[0, { z: -420, s: 1.7, y: -40, o: .35 }], [1.25, { s: 2.3, o: 1 }], [1.7, { o: .5 }], [1.95, { o: 0 }], [3.05, { o: 0 }], [3.6, { o: .8, s: 2 }], [5.2, { o: 0, s: 1.4 }]] });
    mac(sp, [[0, { o: 1 }], [1.9, { o: 1 }], [1.92, { o: 0 }], [3.02, { o: 0 }], [3.04, { o: 1 }]], [[0, { o: 1 }], [1.9, { o: 1 }], [2.16, { o: 0 }], [2.86, { o: 0 }], [3.02, { o: 1 }]]);
    win(sp, 'sheet0', 372, 292); win(sp, 'sheet1', 372, 292);
    win(sp, 'mail0', 362, 292); win(sp, 'mail1', 362, 292);
    win(sp, 'rest', 236, 32, { K: 1.9 }); win(sp, 'plan', 384, 198, { K: 1.9, on: ['sheet0', 'sheet1'] }); win(sp, 'work', 384, 91, { K: 1.9, on: ['sheet0', 'sheet1'] });
    sp.add('ring', { src: own('rChef'), w: 190, h: 110, a: R, K: 1.6 });
    win(sp, 'oct', 620, 228); win(sp, 'nov', 620, 228, { soft: own('nov-s') }); win(sp, 'say1f', 410, 84, { K: 1.9, on: ['oct', 'nov'] }); win(sp, 'say2f', 410, 84, { K: 1.9, on: ['oct', 'nov'] });
    win(sp, 'photos', 580, 384, { soft: own('photos-s') }); win(sp, 'resth', 236, 32, { K: 1.9 });
    sp.add('show', { src: pic('show'), w: 640, h: 400, on: 'photos' });
    for (const i of [0, 1, 2]) sp.add('glow' + i, { src: own('glow' + i), w: 152, h: 92, a: G, K: 1.6 });
    sp.thumb = hand('thumb', 13, 1056, 746); sp.add('thumb', { el: sp.thumb.el, w: 520, h: 367, K: 1.7, flip: 1, draw: sp.thumb.draw });
    sp.click = hand('click', 9, 278, 875); sp.add('click', { el: sp.click.el, w: 139, h: 437, K: 1.8, flip: 1, a: [.46, 0], draw: sp.click.draw });
    return sp;
  }
  function posesA(sp, m) {
    const { vw, vh, small, C, P } = m, V = m.area.voice, H = m.area.hand;
    // where something stands while the camera is inside the screen: pixels from the middle of the window, pixels for each point
    const at = (x, y, z, s, more = {}) => { const k = (1 - C * z / P) / C; return { x: x * k, y: y * k, z, s: s * k, ...more }; };
    const S0 = small ? (vw - 24) / 824 : clamp(vw * .66 / 824, .7, 1.3), S1 = small ? .84 : clamp(Math.min(vw * .7 / 824, vh * .74 / 521), .7, 1.5);
    const y0 = m.heroEnd - vh / 2 + 270 * S0 * .93, hs = small ? Math.min(clamp(vw / 629, .5, .95), H.h / 340) : .84 * clamp(H.w / 720, .7, 1.3), hx = H.x, hy = small ? H.y : 8;
    const cam = [
      [0, { x: 0, y: y0, z: -90, s: S0, rx: small ? 20 : 27, ry: small ? -14 : -21 }],
      [.95, { y: small ? 70 : 34, z: 0, s: S1, rx: 5, ry: -9 }], [1.4, { x: 0, y: small ? 60 : 24, s: S1 * 1.04, rx: 1.5, ry: -4 }],
      [1.95, { x: 0, y: 0, z: 0, s: C, rx: -1.5, ry: 5 }], [3, { x: 0, y: 0, z: 0, s: C, rx: 1.5, ry: -4 }],
      [3.52, { x: hx, y: hy, z: 0, s: hs, rx: 4, ry: -15 }], [4.4, { x: hx, y: hy, z: 0, s: hs * 1.05, rx: 1, ry: -8 }], [4.82, { x: hx }],
      [5.4, { x: hx * .4, y: hy - vh * .12, z: -900, s: hs * 1.05, rx: 16, ry: -2 }]];
    const L = small ? { sx: -52, sy: 66, mx: 62, my: 150, tx: -96, ty: 232, ts: .74 } : { sx: -200, sy: 70, mx: 200, my: 84, tx: -462, ty: 62, ts: 1 };
    const bar = (h, a) => [[0, { y: top(h), ...a }]];
    const vx = -V.x, vy = V.y, ws = small ? clamp(vw / 500, .78, 1.1) * clamp(V.h / 270, .7, 1) : clamp(V.w / 610, .7, 1.3), bs = small ? Math.min(ws * 1.15, (vw - 40) / 410) : ws * 1.02, wx = small ? Math.max(0, 310 * ws - vw / 2 + 18) : vx;
    const wy = vy + (small ? 44 * ws : 62), by = vy - (small ? 82 * ws : 118);
    const month = [[1.78, at(wx - (small ? 0 : 130), wy + 60, 300, ws * 1.06, { o: 0 })], [2.16, at(wx, wy, 34, ws, { o: 1 })], [3, at(wx, wy, 50, ws)], [3.42, { x: at(wx, 0, 0, 1).x * 2, y: 40, z: 4, s: .6 }]];
    const fx = 0, btn = [-206, -70, 66], ph = small ? .8 : .94, py = 34, ring = btn.map(v => v * ph + fx), rr = py + 123 * ph;
    const move = [[3.72, { x: ring[0] }], [3.86, { x: ring[1] }], [3.98, { x: ring[1] }], [4.1, { x: ring[2] }]];
    const glow = (i, a, b) => [[a - .03, { o: 0, x: ring[i], y: rr, z: 60, s: ph }], [a + .03, { o: 1, z: 78 }], [b - .03, { o: 1 }], [b + .03, { o: 0, z: 90 }]];
    sp.pose(cam, {
      sheet0: [[0, { x: L.sx, y: L.sy, z: 5, o: 1 }], [.95, { z: 44 }], [1.18, { o: 1 }], [1.34, { o: 0, z: 52 }]],
      sheet1: [[0, { x: L.sx, y: L.sy, z: 5.6, o: 0 }], [.95, { z: 44.6 }], [1.14, { o: 0 }], [1.28, { o: 1 }], [1.42, { x: L.sx, y: L.sy, z: 54 }], [1.66, { o: 1 }], [1.8, { o: 0 }], [1.95, { x: L.sx * 2.1, y: L.sy * 1.5, z: small ? 330 : 420 }]],
      mail0: [[0, { x: L.mx, y: L.my, z: 9, o: 1 }], [.95, { z: 84 }], [1.32, { o: 1 }], [1.46, { o: 0, z: 90 }]],
      mail1: [[0, { x: L.mx, y: L.my, z: 9.6, o: 0 }], [.95, { z: 84.6 }], [1.26, { o: 0 }], [1.4, { o: 1 }], [1.44, { x: L.mx, y: L.my, z: 96 }], [1.68, { o: 1 }], [1.82, { o: 0 }], [1.95, { x: L.mx * 2.2, y: L.my * 1.7, z: small ? 380 : 480 }]],
      rest: [[0, { y: top(32), z: 7, o: 1 }], [.22, { o: 1 }], [.36, { o: 0, z: 30 }]],
      plan: [[0, { y: top(198), z: 8, o: 0, s: .96 }], [.2, { o: 0 }], [.36, { o: 1, s: 1 }], [.95, { z: 128 }], [1.08, { o: 1, z: 132 }], [1.2, { o: 0, z: 112 }]],
      work: [[1.06, { y: top(91), z: 112, o: 0 }], [1.18, { o: 1, z: 124 }], [1.5, { o: 1, y: top(91), z: 130 }], [1.8, { o: 0, y: top(91) - 60, z: 260 }]],
      ring: [[1.08, { x: L.sx - 60, y: L.sy - 60, z: 80, o: 0 }], [1.16, { o: 1 }], [1.3, { x: L.sx + 10, y: L.sy + 70, z: 86 }], [1.42, { x: L.mx - 40, y: L.my - 20, z: 116 }], [1.58, { o: 1 }], [1.72, { x: L.mx + 30, y: L.my + 60, z: 190, o: 0 }]],
      thumb: [[.42, { x: L.tx - 620, y: L.ty + 330, z: 560, s: L.ts * 1.2, o: 0 }], [.5, { o: 1 }], [.94, { x: L.tx, y: L.ty, z: 236, s: L.ts, f: 0 }], [1.1, { f: 1, x: L.tx + 6, y: L.ty - 8, z: 226 }], [1.24, { f: 1, x: L.tx, y: L.ty }], [1.5, { o: 1 }], [1.62, { x: L.tx - 560, y: L.ty + 300, z: 560, o: 0 }]],
      oct: [...month, [2.72, { o: 1 }], [2.84, { o: 0 }]],
      nov: [[1.78, { o: 0 }], ...month.map(([p, v], i) => [p, { ...v, z: v.z + .7, ...(v.o != null ? { o: 0 } : {}) }]), [2.68, { o: 0 }], [2.8, { o: 1 }], [3.02, { d: 0 }], [3.18, { d: 1, o: 1 }], [3.32, { o: 0 }]],
      say1f: [[1.98, at(vx, by + 40, 330, bs, { o: 0 })], [2.24, at(vx, by, 128, bs, { o: 1 })], [2.44, at(vx, by, 122, bs, { o: 1 })], [2.56, at(vx, by - 26, 66, bs * .92, { o: 0 })]],
      say2f: [[2.5, at(vx, by + 60, 340, bs * 1.04, { o: 0 })], [2.69, at(vx, by, 134, bs, { o: 1 })], [3, at(vx, by, 150, bs, { o: 1 })], [3.24, { x: 0, y: -80, z: 30, s: .5, o: 0 }]],
      photos: [[3.1, { x: fx + (small ? 40 : 300), y: py + 200, z: 430, s: ph * 1.05, o: 0 }], [3.2, { o: 0 }], [3.29, { o: 1 }], [3.58, { x: fx, y: py, z: 46, s: ph, d: 0 }], [4.4, { x: fx, y: py, z: 58, d: 0 }], [4.95, { z: 20, d: 0 }]],
      resth: [[3.1, { y: top(32), z: 6, o: 0 }], [3.3, { o: 1 }], [3.7, { z: 24 }]],
      glow0: glow(0, 3.62, 3.79), glow1: glow(1, 3.79, 4.04), glow2: [...glow(2, 4.04, 4.34)],
      click: [[3.36, { x: ring[0] + 200, y: rr + 420, z: 560, s: small ? .52 : .84, o: 0 }], [3.44, { o: 1 }], [3.7, { x: ring[0] + 6, y: rr + 34, z: 196 }], ...move.slice(1).map(([p, v]) => [p, { x: v.x + 6 }]), [4.14, { f: 0, y: rr + 34 }], [4.22, { f: 1, y: rr + 38 }], [4.34, { f: 1 }], [4.42, { f: 0, x: ring[2] + 6, y: rr + 50, z: 200 }], [4.6, { o: 1 }], [4.86, { x: ring[2] + 160, y: rr + 420, z: 420, o: 0 }]],
      show: [[4.24, { x: 0, y: py - 40, z: 64, s: .7, o: 0 }], [4.34, { o: 1 }], [4.52, { x: 0, y: 2, z: small ? 96 : 110, s: small ? .96 : 1.02 }], [5.4, { x: 0, y: 2, z: 40 }]],
      edge: [[0, { y: -PH / 2 - 10, z: .4, o: 1 }]]
    });
  }

  // ---- second world: he asks first, then a team
  function worldB(pin) {
    const sp = new Space($('.scene', pin)); sp.K = 1.5; sp.add('glow', { el: make('glow'), w: 900, h: 620, K: .4, keys: [[-1, { z: -420, s: 1.6, y: -40, o: 0 }], [.3, { o: .9, s: 2.2 }], [1.5, { o: .55 }], [2.1, { o: 1 }], [3.2, { o: 0, s: 1.5 }]] }); mac(sp);
    win(sp, 'sheet1', 372, 292, { soft: own('sheet1-s') }); win(sp, 'mail1', 362, 292, { soft: own('mail1-s') }); sp.add('ring', { src: own('rChef'), w: 190, h: 110, a: R, K: 1.6 });
    win(sp, 'ask', 384, 152, { K: 1.9, on: 'mail1' }); win(sp, 'team', 410, 156, { K: 1.9 });
    win(sp, 'tpage', 378, 316, { soft: own('tpage-s') }); win(sp, 'ttable', 378, 136, { on: 'tpage', soft: own('ttable-s') }); win(sp, 'ttext', 378, 136, { on: 'ttable', soft: own('ttext-s') });
    for (const n of ['rBasil', 'rPepper', 'rMango']) sp.add(n, { src: own(n), w: 190, h: 110, a: R, K: 1.6 });
    return sp;
  }
  function posesB(sp, m) {
    const { vw, vh, small } = m, side = m.area.ask, u = m.area.team, s = small ? Math.min(.92, side.h / 250) : .86 * clamp(side.w / 720, .7, 1.3), t = small ? Math.min(clamp(vw / 629, .5, .9), u.h / 420) : s * .97, x = side.x, y = small ? side.y : 10, ty = small ? u.y : 24, ay = small ? 98 - vh / 2 + 249 * s : y;
    const q = small ? { y: 38, s: .7 } : { y: 100, s: 1 };
    const T = small ? { a: [-86, 58], b: [70, 146], c: [-30, 230], k: .98, z: [40, 110, 190] } : { a: [-252, 62], b: [206, -4], c: [92, 190], k: 1.02, z: [70, 160, 250] };
    const from = (q, [px, py], z, k) => [[1.2 + q, { x: small ? 30 : 260, y: small ? 260 : 420, z: small ? 380 : 560, s: k * 1.05, o: 0 }], [1.3 + q, { o: 0 }], [1.46 + q, { o: 1 }], [1.82 + q, { x: px * .82, y: py * .9, z: z * .9, s: k }], [2.4, { x: px, y: py, z, d: 0 }], [3.4, { x: px * 1.12, y: py * 1.1, z: z * 1.25, d: .9 }]];
    const rg = ([px, py], z, dx, dy, q) => [[1.86 + q, { x: px * .82 + dx, y: py * .9 + dy, z: z + 60, o: 0 }], [2 + q, { o: 1, z: z + 26 }], [2.4, { x: px + dx + 24, y: py + dy + 14, z: z + 30 }], [2.75, { o: 1 }], [3.05, { o: 0 }]];
    sp.pose([
      [-1, { x: small ? 0 : -x - 230, y: vh * .2, z: 260, s: s * 1.25, rx: -20, ry: -26 }], [.12, { x: -x, y: ay, z: 0, s, rx: 4, ry: 13 }], [1.22, { x: -x, y: ay, z: 20, s: s * 1.05, rx: 1, ry: 6 }],
      [1.8, { x, y: ty, z: -120, s: t, rx: 6, ry: -14 }], [2.4, { x, y: ty, z: -90, s: t, rx: 4, ry: -9 }], [2.95, { x }], [3.4, { x: x * .4, y: ty - vh * .1, z: -950, s: t, rx: 18, ry: -2 }]], {
      sheet1: [[-1, { x: small ? -96 : -190, ...q, z: 8, o: 1 }], [.1, { z: 24, d: 0 }], [.45, { d: .5, z: 18 }], [1.12, { o: 1, z: 18, s: q.s, d: .5 }], [1.5, { o: 0, z: 4, s: q.s * .84, d: 1 }]],
      mail1: [[-1, { x: small ? 86 : 176, ...q, z: 12, o: 1 }], [.1, { z: 46, d: 0 }], [.5, { d: .38, z: 34 }], [1.14, { o: 1, z: 34, s: q.s, d: .38 }], [1.52, { o: 0, z: 5, s: q.s * .84, d: 1 }]],
      ring: [[-.5, { x: small ? 20 : 130, y: small ? 40 : 120, z: 60, o: 0 }], [-.2, { o: 1 }], [.2, { x: small ? 90 : 196, y: small ? 70 : 150, z: 66 }], [.5, { o: 1 }], [.7, { o: 0 }]],
      ask: [[-.4, { y: top(152), z: 14, o: 0, s: .98 }], [-.05, { o: 1 }], [.55, { y: top(152) + (small ? 6 : 30), z: small ? 60 : 150, s: 1 }], [1.12, { o: 1, z: small ? 66 : 164, y: top(152) + (small ? 6 : 34) }], [1.42, { o: 0, z: 30, y: top(152), s: .94 }]],
      team: [[1.4, { y: top(156) - (small ? 40 : 0), z: 20, o: 0, s: small ? 1.5 : 1.05 }], [1.7, { o: 1, z: small ? 24 : 60 }], [2.4, { z: small ? 30 : 84, o: 1 }]],
      tpage: from(0, T.a, T.z[0], T.k), ttable: from(.08, T.b, T.z[1], T.k), ttext: from(.16, T.c, T.z[2], T.k),
      rBasil: rg(T.a, T.z[0], -20, 60, 0), rPepper: rg(T.b, T.z[1], 60, 24, .06), rMango: rg(T.c, T.z[2], 40, 10, .12),
      dim: [[1.3, { z: .5, o: 0 }], [1.9, { o: .42 }]]
    });
  }

  // ---- the small spaces inside the cards; 640 points across, place 0 (coming in) to 1 (in the middle of the window)
  const MINI = {
    background(sp) {
      const w = make('wall'); const im = make('', w, 'img'); im.alt = ''; sp.todo.push([im, pic('wall')]); sp.add('wall', { el: w, w: 800, h: 499, K: 1, keys: [[0, { z: -60, s: 1.02 }], [1, { z: -110 }]] });
      win(sp, 'idle', 440, 330, { soft: own('idle-s'), keys: [[0, { x: -120, y: 58, z: 2, s: .82 }], [1, { x: -128, y: 54, z: 12 }]] });
      sp.add('ring', { src: own('rChef'), w: 190, h: 110, a: R, keys: [[0, { x: -170, y: 0, z: 30, s: .9 }], [1, { x: -60, y: 64, z: 44 }]] });
      win(sp, 'fill', 384, 77, { K: 1.7, keys: [[0, { y: -146, z: 12, s: .8, x: 40 }], [1, { z: 52, y: -142 }]] });
      win(sp, 'holiday', 390, 226, { on: 'idle', keys: [[0, { x: 190, y: 130, z: 210, s: .82 }], [1, { x: 148, y: 78, z: 104 }]] });
    },
    long(sp) { win(sp, 'kplan', 350, 227, { soft: own('kplan-s'), keys: [[0, { x: -70, y: -20, z: 60, s: 1.05, d: 0 }], [1, { x: -118, y: -46, z: -60, d: .28 }]] }); win(sp, 'kbroken', 384, 178, { on: 'kplan', keys: [[0, { x: 150, y: 170, z: 300 }], [1, { x: 78, y: 62, z: 70 }]] }); },
    routine(sp) { win(sp, 'kdone', 384, 96, { soft: own('kdone-s'), keys: [[0, { x: -40, y: -70, z: 60, d: 0 }], [1, { x: -92, y: -98, z: -50, d: .1 }]] }); win(sp, 'kvalue', 360, 164, { on: 'kdone', keys: [[0, { x: 130, y: 160, z: 300, s: 1.08 }], [1, { x: 66, y: 44, z: 70 }]] }); },
    answers(sp) { win(sp, 'ktable', 440, 224, { soft: own('ktable-s'), keys: [[0, { x: 80, y: 40, z: 60, s: .82, d: 0 }], [1, { x: 128, y: 72, z: -40, d: 0 }]] }); win(sp, 'kchart', 440, 374, { on: 'ktable', keys: [[0, { x: -190, y: 120, z: 280, s: .78 }], [1, { x: -128, y: -6, z: 46 }]] }); },
    language(sp) { const e = { w: 520, h: 470, K: 1.2 }, a = { ry: 46, y: 24, s: .6 }, b = { ry: 17 }; const [one, two] = ar ? ['langar', 'langen'] : ['langen', 'langar'];
      sp.add('one', { ...e, src: pic(one), on: 0, keys: [[0, { ...a, x: -190, z: 60 }], [1, { ...b, x: -158, z: 0, y: 0 }]] }); sp.add('two', { ...e, src: pic(two), on: 0, keys: [[0, { ...a, ry: -46, x: 190, z: 60 }], [1, { ry: -17, x: 158, z: 0, y: 0 }]] }); },
    connect(sp) { win(sp, 'term', 680, 330, { keys: [[0, { x: 0, y: 60, z: -20, s: .84 }], [1, { y: 44, z: -70 }]] }); win(sp, 'work', 384, 91, { K: 1.7, on: 'term', keys: [[0, { x: 60, y: 90, z: 300, s: 1 }], [1, { x: 0, y: -118, z: 60 }]] }); }
  };

  // ---- the light behind everything: three layers of the same folds, and a colour for every chapter that flows into the next
  const MOODS = ['hero', 'voice', 'hand', 'safety', 'team', 'rest']; let sky = null;
  function heaven() {
    const box = $('.sky'); if (!box) return; sky = { box, l: $$('.fold', box).map(e => ({ e, im: {} })) };
    for (const [i, l] of sky.l.entries()) for (const m of MOODS) { const e = l.im[m] = m === 'hero' ? $('i', l.e) : make('', l.e.firstElementChild, 'i'); if (m !== 'hero') { e.style.opacity = 0; e.style.visibility = 'hidden'; } e.dataset.src = `sky-${m}-${i}`; }
  }
  const paint = () => { for (const l of sky.l) for (const m of MOODS) if (m !== 'hero') l.im[m].style.backgroundImage = `url("${pic(l.im[m].dataset.src)}")`; };
  function weather() { // where each colour is at its fullest, and how low the nearer folds lie, so that none runs through a text
    const [a, b] = [pins[0].top, pins[1].top], low = m.low - vh, end = document.documentElement.scrollHeight - vh, k = (list, v) => track(list.map(([y, o]) => [y, o * v]));
    sky.at = [[0, 'hero'], [a + 1.2 * vh, 'hero'], [a + 1.95 * vh, 'voice'], [a + 3 * vh, 'voice'], [a + 3.6 * vh, 'hand'], [b - .75 * vh, 'hand'], [b - .05 * vh, 'safety'], [b + 1.15 * vh, 'safety'], [b + 1.85 * vh, 'team'], [low - .5 * vh, 'team'], [low + .35 * vh, 'rest'], [end + vh, 'rest']];
    const low1 = [[0, 0], [a + 1.2 * vh, -.03], [a + 2.1 * vh, .24], [a + 3 * vh, .22], [a + 3.7 * vh, .26], [a + 5 * vh, .2], [b, .27], [b + 1.1 * vh, .24], [b + 1.9 * vh, .27], [b + 3.4 * vh, .2], [Math.max(low, b + 3.6 * vh), .1], [end + 2 * vh, .02]];
    sky.l[0].y = track([[0, 0], [end + vh, -.07 * vh]]); sky.l[1].y = k(low1, vh); sky.l[2].y = k(low1.map(([y, o]) => [y, o * 1.45]), vh);
    sky.l[0].x = track([[0, 0], [b, .02 * m.vw * D], [end + vh, -.02 * m.vw * D]]); sky.l[1].x = track([[0, 0], [a + 3 * vh, -.03 * m.vw * D], [b + vh, .03 * m.vw * D], [end + vh, 0]]); sky.l[2].x = track([[0, 0], [a + 3 * vh, .045 * m.vw * D], [b + vh, -.045 * m.vw * D], [end + vh, 0]]);
  }
  function drawSky() {
    let i = 0; while (i < sky.at.length - 2 && cur >= sky.at[i + 1][0]) i++; const [y0, from] = sky.at[i], [y1, to] = sky.at[i + 1], t = clamp((cur - y0) / Math.max(1, y1 - y0)), e = from === to ? 0 : t * t * (3 - 2 * t);
    for (const l of sky.l) {
      l.e.style.transform = `translate3d(${n2(l.x(cur))}px,${n2(l.y(cur))}px,0)`;
      for (const n of MOODS) { const o = n === from ? 1 : n === to ? Math.round(e * 500) / 500 : 0, im = l.im[n]; if (im.o === o && im.z === (n === to)) continue; im.o = o; im.z = n === to; im.style.opacity = o; im.style.visibility = o ? 'visible' : 'hidden'; im.style.zIndex = im.z ? 1 : 0; }
    }
  }

  // ---- the page
  const pins = [], cards = [], rises = [], marks = []; let built = false, on = false, m = null, vh = 0, cur = 0, goal = 0, last = 0, raf = 0, svh;
  const STOPS = { a: { voice: 2.62, hands: 3.82 }, b: { safety: .6, more: 2.2 } };
  const ACTS = { // when a text comes from the front, stands, and goes back
    hero: s => [[0, { o: 1, y: 0, z: 0 }], [.1, { o: 1 }], [.5, { o: 0 }], [.8, { y: -.42, z: 300 }]],
    voice: s => [[1.72, { o: 0, z: s ? 140 : 260, y: .05 }], [2.08, { o: 1, z: 0, y: 0 }], [2.92, { o: 1, z: 0 }], [3.16, { o: 0, z: -420, y: -.03 }]],
    hand: s => [[3.46, { o: 0, z: s ? 140 : 260, y: .05 }], [3.74, { o: 1, z: 0, y: 0 }], [s ? 4.36 : 4.44, { o: 1, z: 0 }], [s ? 4.58 : 4.74, { o: 0, z: -420, y: -.05 }]],
    ask: () => [[-.5, { o: 0, z: 200, y: .06 }], [-.02, { o: 1, z: 0, y: 0 }], [1.06, { o: 1, z: 0 }], [1.28, { o: 0, z: -420, y: -.03 }]],
    team: s => [[1.68, { o: 0, z: s ? 140 : 260, y: .05 }], [1.94, { o: 1, z: 0, y: 0 }], [s ? 2.36 : 2.44, { o: 1, z: 0 }], [s ? 2.58 : 2.74, { o: 0, z: -420, y: -.05 }]]
  };
  function build() {
    built = true; svh = make('svh', document.body); heaven();
    for (const w of $$('.world')) {
      const pin = $('.pin', w), k = w.dataset.w, sp = (k === 'a' ? worldA : worldB)(pin); sp.poses = k === 'a' ? posesA : posesB;
      pins.push({ k, w, pin, sp, long: k === 'a' ? 6.4 : 4.4, fade: track(k === 'a' ? [[4.5, 1], [4.95, 0]] : [[2.5, 1], [2.95, 0]]), acts: $$('.act', pin).map(e => ({ e, k: e.dataset.act })) });
      for (const id in STOPS[k]) { const e = make('mark', null, 'i'), of = document.getElementById(id); e.dataset.of = id; e.ariaHidden = 'true'; w.prepend(e); marks.push([e, of, id]); }
      for (const a of $$('.act', pin)) a.addEventListener('focusin', () => { if (on && !(a.style.opacity > .6)) scrollTo({ top: spot(a.dataset.act === 'hero' ? 'page' : a.dataset.id), behavior: 'instant' }); });
    }
    for (const e of $$('.card')) {
      const c = { e, t: [0, 0], g: [0, 0] }, k = e.dataset.k; if (MINI[k]) { c.sp = new Space(make('mini', null)); c.sp.K = 1.25; e.prepend(c.sp.el); MINI[k](c.sp); }
      cards.push(c);
      if (matchMedia('(hover:hover) and (pointer:fine)').matches) {
        e.addEventListener('pointermove', v => { const r = c.box || (c.box = e.getBoundingClientRect()); c.g = [-(((v.clientY - r.top) / r.height) - .5) * 5, (((v.clientX - r.left) / r.width) - .5) * 5]; wake(); });
        e.addEventListener('pointerleave', () => { c.g = [0, 0]; c.box = 0; wake(); });
      }
    }
    for (const e of $$('.sheet .fact,.sheet .films,section.low .head,section.low .fact,section.low .tw,.start>div,ol.then li')) rises.push({ e });
    pins[0].sp.load().then(() => { pins[0].sp.el.classList.add('ready'); pins[0].sp.p = NaN; wake(); return Promise.all([pins[0].sp.thumb.load(), pins[0].sp.click.load()]); }).then(async () => { pins[0].sp.p = NaN; wake(); if (sky) paint(); await pins[1].sp.load(); pins[1].sp.el.classList.add('ready'); for (const c of cards) if (c.sp) await c.sp.load(); }); // the rest, one after the other, before anybody gets there
  }
  const pageTop = e => { let y = 0; for (; e; e = e.offsetParent) y += e.offsetTop; return y; };
  function spot(id) { // where in the page a chapter is
    for (const q of pins) if (STOPS[q.k][id]) return q.top + STOPS[q.k][id] * vh;
    const e = document.getElementById(id); return !e || id === 'page' ? 0 : pageTop(e) - 62;
  }
  // an address like #more belongs to a place in the scroll while the page has depth, and to its section when it is plain
  const address = deep => { for (const [e, of, id] of marks) { if (of) of.id = deep ? '' : id; e.id = deep ? id : ''; if (deep) e.style.top = STOPS[e.parentElement.dataset.w][id] * vh + 'px'; } };
  function measure() {
    if (!built) build();
    root.classList.add('deep'); const vw = root.clientWidth, sh = svh.offsetHeight, small = vw <= 900; vh = pins[0].pin.offsetHeight;
    // a text that does not fit in the window (large type, a very low window) is better on the plain page
    let fits = sh >= 540 && vw >= 320; const h = {};
    for (const q of pins) for (const a of q.acts) { a.box = a.box || $('.in', a.e); h[a.k] = a.box.offsetHeight; }
    const text = Math.max(h.voice, h.ask, h.hand, h.team), room = sh - 62;
    if (small ? room - Math.max(h.voice, h.ask) < 200 || h.hero > room - 40 : text > room - 40) fits = false;
    if (!fits) { root.classList.remove('deep'); return false; }
    const C = Math.max(vw / PW, vh / PH) * 1.13, P = small ? 1100 : 1500, wide = Math.min(1120, vw - 40), col = Math.min(400, wide * .38), out = Math.min(260, (vw - wide) * .3);
    const area = k => small ? (() => { const b = room - h[k] - 34; return { x: 0, y: 62 + b / 2 - vh / 2, w: vw, h: b }; })() : { x: (col + 50 + out) / 2, y: 20, w: wide - col - 50 + out, h: room };
    m = { vw, vh, small, C, P, area: { voice: area('voice'), hand: area('hand'), ask: area('ask'), team: area('team') }, heroEnd: pins[0].acts[0].box.offsetTop + h.hero + (small ? 26 : 62) };
    for (const q of pins) {
      q.w.style.height = q.long * vh + 'px'; q.pin.style.perspective = P + 'px';
      q.top = pageTop(q.w); q.sp.poses(q.sp, m);
      for (const a of q.acts) a.e.style.setProperty('--th', h[a.k] + 'px');
      // a text that comes or goes in depth stays in its own column, clear of the Mac beside it
      for (const a of q.acts) { const b = a.box.lastElementChild; let x = b.offsetWidth / 2; for (let e = b; e && e !== a.e; e = e.offsetParent) x += e.offsetLeft; a.cx = small || a.k === 'hero' ? 0 : x - vw / 2; }
      for (const a of q.acts) a.t = tracks(ACTS[a.k](small));
    }
    m.low = pageTop($('section.low')); if (sky) weather();
    for (const c of cards) { c.y = pageTop(c.e); c.h = c.e.offsetHeight; c.box = 0; if (c.sp) { const w = c.sp.el.clientWidth; c.sp.el.style.perspective = '1100px'; c.sp.pose([[0, { s: w / 640, rx: 9 }], [1, { s: w / 640, rx: 0 }]], {}); } }
    for (const r of rises) { r.y = pageTop(r.e); r.h = r.e.offsetHeight; }
    return true;
  }
  function draw() {
    if (sky) drawSky();
    for (const q of pins) {
      const p = (cur - q.top) / vh, near = p > -1.25 && p < q.long + .1; q.sp.on(near); if (!near) continue;
      const veil = q.fade(p); if (q.veil !== veil) q.sp.el.style.opacity = q.veil = veil;
      if (q.sp.todo.length) q.sp.load().then(() => { q.sp.el.classList.add('ready'); q.sp.p = NaN; wake(); });
      q.sp.draw(clamp(p, -1, q.long - 1));
      for (const a of q.acts) {
        const o = a.t.o(p), t = `translate3d(${n2(-a.cx * a.t.z(p) / m.P)}px,${n2(a.t.y(p) * vh)}px,${n2(a.t.z(p))}px)`; put2(a.e, t, o);
      }
    }
    for (const c of cards) {
      const q = clamp((cur + vh * 1.12 - c.y) / (vh * .5 + Math.min(c.h, vh) * .35)), near = c.y < cur + vh * 1.5 && c.y + c.h > cur - vh * .4; if (c.sp) c.sp.on(near); c.e.classList.toggle('near', near);
      if (!near) continue; const e = 1 - (1 - q) ** 3, z = -240 * (1 - e), k = `perspective(1200px) translate3d(0,${n2(50 * (1 - e))}px,${n2(z)}px) rotateX(${n2(13 * (1 - e) + c.t[0])}deg) rotateY(${n2(c.t[1])}deg)`;
      if (c.k !== k) c.e.style.transform = c.k = k; const o = clamp(.25 + q * 1.6); if (c.o !== o) c.e.style.opacity = c.o = o;
      if (c.sp) { if (c.sp.todo.length) c.sp.load().then(() => { c.sp.p = NaN; wake(); }); c.sp.draw(e, c.t[0] * 1.6, c.t[1] * 1.6); }
    }
    for (const r of rises) {
      const q = clamp((cur + vh - r.y) / (vh * .3)); if (r.q === q) continue; r.q = q; const e = 1 - (1 - q) ** 3;
      r.e.style.transform = q === 1 ? '' : `perspective(1000px) translate3d(0,${n2(34 * (1 - e))}px,${n2(-130 * (1 - e))}px) rotateX(${n2(8 * (1 - e))}deg)`; r.e.style.opacity = q === 1 ? '' : clamp(.3 + q * 1.4);
    }
  }
  const put2 = (e, t, o) => { put(e, t, 1); if (o < .004) o = 0; o = Math.round(o * 500) / 500; if (e.op !== o) { e.style.opacity = e.op = o; e.style.pointerEvents = o > .5 ? '' : 'none'; } };
  function frame(now) {
    raf = 0; if (!on) return; const dt = Math.min(.05, (now - last) / 1000 || .016); last = now; let busy = false;
    if (Math.abs(goal - cur) > vh * 2) cur = goal - Math.sign(goal - cur) * vh * 2;
    cur += (goal - cur) * (1 - Math.exp(-dt * 10)); if (Math.abs(goal - cur) < .3) cur = goal; else busy = true;
    for (const c of cards) for (const i of [0, 1]) { const d = c.g[i] - c.t[i]; if (Math.abs(d) > .01) { c.t[i] += d * (1 - Math.exp(-dt * 8)); busy = true; } else c.t[i] = c.g[i]; }
    draw(); if (busy) wake();
  }
  function wake() { if (!raf && on) { if (performance.now() - last > 100) last = performance.now() - 16; raf = requestAnimationFrame(frame); } }

  // ---- films: the old one goes back into the depth, the new one comes from the front
  window.changeFilm = (film, set) => {
    if (!on || !film.animate) return set(film);
    const box = film.parentElement; $$('video.old', box).forEach(v => v.remove());
    const next = film.cloneNode(false); next.removeAttribute('src'); set(next); film.classList.add('old'); film.after(next); film.pause();
    const e = 'cubic-bezier(.3,.25,.15,1)';
    film.animate([{ transform: 'none', opacity: 1 }, { transform: `translate3d(${-60 * D}px,-10px,-520px) rotateY(${10 * D}deg)`, opacity: 0 }], { duration: 760, easing: e, fill: 'forwards' }).onfinish = () => film.remove();
    next.animate([{ transform: `translate3d(${-10 * D}px,30px,280px) rotateY(${-9 * D}deg)`, opacity: 0 }, { opacity: 1, offset: .45 }, { transform: 'none', opacity: 1 }], { duration: 980, easing: e });
    return next;
  };

  // ---- getting to a place: menu, address, keyboard, the other language
  const here = () => { const y = goal + vh * .3; let id = ''; for (const k of ['voice', 'hands', 'safety', 'more', 'data', 'start']) if (spot(k) <= y) id = k; return id; };
  function go(id, how) {
    const e = $(`[data-id="${id}"]`) || document.getElementById(id); if (!e) return false;
    scrollTo({ top: spot(id), behavior: how }); e.tabIndex = -1; e.focus({ preventScroll: true }); return true;
  }
  addEventListener('click', v => {
    const a = v.target.closest && v.target.closest('a[href]'); if (!a || !on || v.ctrlKey || v.metaKey || v.shiftKey || v.button) return; const h = a.getAttribute('href');
    if (h[0] === '#' && go(h.slice(1), 'smooth')) { v.preventDefault(); history.pushState(null, '', h); }
    if (a.matches('.lang')) { const id = here(); a.href = h.split('#')[0] + (id ? '#' + id : ''); }
  });
  addEventListener('hashchange', () => on && location.hash && go(location.hash.slice(1), 'instant'));

  function set() {
    const was = on; on = !quiet.matches && measure();
    address(on); if (!on) { root.classList.remove('deep'); if (built) for (const e of [...pins.flatMap(q => [q.w, ...q.acts.map(a => a.e)]), ...cards.map(c => c.e), ...rises.map(r => r.e)]) { e.style.height = e.style.transform = e.style.opacity = e.style.visibility = e.style.pointerEvents = ''; e.t = e.o = e.op = e.off = undefined; } for (const c of cards) c.k = c.o = undefined; for (const r of rises) r.q = undefined; return; }
    goal = scrollY; if (!was) cur = goal; for (const r of rises) r.q = undefined; last = performance.now(); draw(); wake();
  }
  try {
    set(); let size = [innerWidth, innerHeight], wait = 0;
    if (on && location.hash) { const id = location.hash.slice(1); requestAnimationFrame(() => go(id, 'instant')); }
    addEventListener('scroll', () => { goal = scrollY; wake(); }, { passive: true });
    addEventListener('resize', () => { // a phone's address bar comes and goes: that is not a new size
      if (innerWidth === size[0] && Math.abs(innerHeight - size[1]) < 130 && matchMedia('(pointer:coarse)').matches) return; clearTimeout(wait);
      wait = setTimeout(() => { const id = on && here(), off = on ? (scrollY - spot(id || 'page')) / vh : 0; size = [innerWidth, innerHeight]; set(); if (on && id) scrollTo({ top: spot(id) + off * vh, behavior: 'instant' }); }, 120);
    });
    addEventListener('load', () => { if (on) { set(); } }); quiet.addEventListener('change', set);
    if (document.fonts) document.fonts.ready.then(() => on && set());
  } catch (e) { on = false; root.classList.remove('deep'); throw e; }
})();
