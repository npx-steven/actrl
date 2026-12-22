/* Procedural 3D models of three GE air conditioner types, one shared engine.
   portable  GE Profile PPHH12WWF   31.3 H x 17.9 W x 16.3 D in
   window    GE AHP08LZ             12.63 H x 18.57 W x 15.33 D in
   wall      GE GS12WP2BEB          12.25 H x 36 W x 8.375 D in (ductless high-wall)
   Units are inches. Needs three.js r149 on window.THREE. No brand marks are drawn.
   ACModels.create(canvas, { type, view }) -> { setOn, setMode, setFan, setSwing, setDisplay, dispose }
   ACModel.create(canvas) is kept as a drop-in for the earlier portable-only script. */
(function () {
  var THREE = window.THREE, PI = Math.PI;

  // ---------- geometry helpers ----------
  var FINE = false;   // product view gets finer curves than the 306 x 250 pt popover
  function roundedRect(w, d, r) {
    var s = new THREE.Shape(), x = -w / 2, y = -d / 2;
    s.moveTo(x + r, y);
    s.lineTo(x + w - r, y); s.absarc(x + w - r, y + r, r, -PI / 2, 0, false);
    s.lineTo(x + w, y + d - r); s.absarc(x + w - r, y + d - r, r, 0, PI / 2, false);
    s.lineTo(x + r, y + d); s.absarc(x + r, y + d - r, r, PI / 2, PI, false);
    s.lineTo(x, y + r); s.absarc(x + r, y + r, r, PI, PI * 1.5, false);
    return s;
  }
  // Slab with rounded corners and edges, w (x) by h (y), thickness t (z), centred.
  function slab(w, h, t, bevel, r) {
    r = r == null ? Math.min(w, h) * 0.12 : r;
    var g = new THREE.ExtrudeGeometry(roundedRect(w - bevel * 2, h - bevel * 2, Math.max(0.02, r - bevel)), {
      depth: Math.max(0.005, t - bevel * 2), bevelEnabled: true, bevelThickness: bevel, bevelSize: bevel, bevelSegments: bevel > 0.045 ? (FINE ? 3 : 2) : 1, curveSegments: r > 0.25 ? (FINE ? 8 : 5) : r > 0.12 ? 3 : 1
    });
    g.translate(0, 0, -(t - bevel * 2) / 2); return g;
  }
  /* A moulded shell: rounded-rectangle footprint w (x) by d (z), with top and bottom heights that vary
     along z, softly rounded edges and an optional rectangular opening in the top. Smooth normals. */
  function shellGeo(o) {
    var w = o.w, d = o.d, r = o.r, b = o.b || 0.01, bb = o.bb == null ? 0.06 : o.bb, top = o.top, bot = o.bot, H = o.hole;
    var pts = [], i, j, k, C = FINE ? 12 : 8;
    for (i = 0; i <= C; i++) { var a = i / C * PI / 2; pts.push([w / 2 - r + Math.sin(a) * r, -d / 2 + r - Math.cos(a) * r, Math.sin(a), -Math.cos(a)]); }
    var zs = [], n = o.rows ? (FINE ? o.rows : Math.round(o.rows * 0.6)) : 3, z0 = -d / 2 + r, z1 = d / 2 - r;
    for (i = 1; i < n; i++) zs.push(z0 + (z1 - z0) * i / n);
    if (H) zs = zs.filter(function (z) { return Math.abs(z - H.z0) > 0.05 && Math.abs(z - H.z1) > 0.05; }).concat(H.z1 > z1 ? [H.z0] : [H.z0, H.z1]);
    zs.sort(function (p, q) { return p - q; }).forEach(function (z) { pts.push([w / 2, z, 1, 0]); });
    var arcs = []; for (i = 0; i <= C; i++) arcs.push(i / C * PI / 2);
    if (H && H.z1 > z1) { var ah = Math.asin((H.z1 - z1) / (r - b)); arcs = arcs.filter(function (q) { return Math.abs(q - ah) > 0.05 || q === 0; }).concat([ah]).sort(function (p, q) { return p - q; }); }
    arcs.forEach(function (a2) { pts.push([w / 2 - r + Math.cos(a2) * r, d / 2 - r + Math.sin(a2) * r, Math.cos(a2), Math.sin(a2)]); });
    var N = pts.length, pos = [], uv = [], idx = [];
    function vert(x, y, z) { pos.push(x, y, z); uv.push((x + z * 0.7) / 6, (y + z * 0.7) / 6); return pos.length / 3 - 1; }
    function ring(inset, yf) {
      var R = [];
      for (i = 0; i < N; i++) R.push(vert(pts[i][0] - pts[i][2] * inset, yf(pts[i][1] - pts[i][3] * inset), pts[i][1] - pts[i][3] * inset));
      for (i = N - 1; i >= 0; i--) R.push(vert(-pts[i][0] + pts[i][2] * inset, yf(pts[i][1] - pts[i][3] * inset), pts[i][1] - pts[i][3] * inset));
      return R;
    }
    var rings = [], S = o.b > 0.15 ? (FINE ? 6 : 4) : 2;
    for (k = 0; k <= S; k++) (function (q) { rings.push(ring(bb * (1 - Math.sin(q)), function (z) { return bot(z) + bb * (1 - Math.cos(q)); })); })(k / S * PI / 2);
    for (k = 0; k <= S; k++) (function (q) { rings.push(ring(b * (1 - Math.cos(q)), function (z) { return top(z) - b * (1 - Math.sin(q)); })); })(k / S * PI / 2);
    for (k = 0; k < rings.length - 1; k++) for (i = 0; i < 2 * N; i++) {
      var i2 = (i + 1) % (2 * N), A = rings[k][i], B = rings[k][i2], D = rings[k + 1][i], E = rings[k + 1][i2];
      idx.push(A, D, B, B, D, E);
    }
    var cols = [], M = 4, X = w / 2 - b;
    for (j = 0; j <= M; j++) cols.push(-1 + 2 * j / M);
    if (H) cols = cols.filter(function (c) { return Math.abs(c * X - H.x0) > 0.2 && Math.abs(c * X - H.x1) > 0.2; }).concat([H.x0 / X, H.x1 / X]).sort(function (p, q) { return p - q; });
    function colX(c, hx, hole) {
      if (!hole || hx >= X - 1e-4) return c * hx; var x = c * X;
      if (hx <= Math.max(H.x1, -H.x0)) return c * hx;
      if (x > H.x1) return H.x1 + (x - H.x1) * (hx - H.x1) / (X - H.x1); if (x < H.x0) return H.x0 - (H.x0 - x) * (hx + H.x0) / (X + H.x0); return x;
    }
    function cap(R, inset, yf, flip, hole) {
      var grid = [];
      for (i = 0; i < N; i++) {
        var row = [], hx = 0, z = 0; hx = pts[i][0] - pts[i][2] * inset; z = pts[i][1] - pts[i][3] * inset;
        for (j = 0; j < cols.length; j++) row.push(j === 0 ? R[2 * N - 1 - i] : j === cols.length - 1 ? R[i] : vert(colX(cols[j], hx, hole), yf(z), z));
        grid.push(row);
      }
      for (i = 0; i < N - 1; i++) for (j = 0; j < cols.length - 1; j++) {
        if (hole) { var zc = (pts[i][1] - pts[i][3] * inset + pts[i + 1][1] - pts[i + 1][3] * inset) / 2, xc = (cols[j] + cols[j + 1]) / 2 * X; if (zc > H.z0 && zc < H.z1 && xc > H.x0 && xc < H.x1) continue; }
        var a = grid[i][j], c = grid[i][j + 1], e = grid[i + 1][j], f = grid[i + 1][j + 1];
        if (flip) idx.push(a, c, e, c, f, e); else idx.push(a, e, c, c, e, f);
      }
    }
    cap(rings[rings.length - 1], b, top, false, H);
    cap(rings[0], bb, bot, true, null);
    var g = new THREE.BufferGeometry();
    g.setAttribute('position', new THREE.Float32BufferAttribute(pos, 3));
    g.setAttribute('uv', new THREE.Float32BufferAttribute(uv, 2));
    g.setIndex(idx); g.computeVertexNormals(); return g;
  }
  // The inside of an opening: four walls following the surface, and a floor `depth` below it.
  function wellGeo(H, top, depth) {
    var n = 6, pos = [], idx = [], i;
    function quad(a, b, c, d) { var s = pos.length / 3; [a, b, c, d].forEach(function (p) { pos.push(p[0], p[1], p[2]); }); idx.push(s, s + 1, s + 2, s, s + 2, s + 3); }
    for (i = 0; i < n; i++) {
      var za = H.z0 + (H.z1 - H.z0) * i / n, zb = H.z0 + (H.z1 - H.z0) * (i + 1) / n, ta = top(za), tb = top(zb);
      quad([H.x0, ta, za], [H.x0, tb, zb], [H.x0, tb - depth, zb], [H.x0, ta - depth, za]);
      quad([H.x1, ta - depth, za], [H.x1, tb - depth, zb], [H.x1, tb, zb], [H.x1, ta, za]);
      quad([H.x0, ta - depth, za], [H.x0, tb - depth, zb], [H.x1, tb - depth, zb], [H.x1, ta - depth, za]);
    }
    quad([H.x0, top(H.z0), H.z0], [H.x0, top(H.z0) - depth, H.z0], [H.x1, top(H.z0) - depth, H.z0], [H.x1, top(H.z0), H.z0]);
    quad([H.x1, top(H.z1), H.z1], [H.x1, top(H.z1) - depth, H.z1], [H.x0, top(H.z1) - depth, H.z1], [H.x0, top(H.z1), H.z1]);
    var g = new THREE.BufferGeometry(); g.setAttribute('position', new THREE.Float32BufferAttribute(pos, 3)); g.setIndex(idx); g.computeVertexNormals(); return g;
  }
  // Piecewise-linear profile with rounded corners, sampled as a function of one variable.
  function profile(points, soft) {
    function raw(z) {
      if (z <= points[0][0]) return points[0][1];
      for (var i = 1; i < points.length; i++) if (z <= points[i][0]) { var a = points[i - 1], b = points[i]; return a[1] + (b[1] - a[1]) * (z - a[0]) / (b[0] - a[0]); }
      return points[points.length - 1][1];
    }
    return function (z) { var s = 0; for (var k = -8; k <= 8; k++) s += raw(z + soft * k / 8); return s / 17; };
  }

  // ---------- textures ----------
  function canvasTex(w, h, draw, srgb) {
    var c = document.createElement('canvas'); c.width = w; c.height = h; draw(c.getContext('2d'), w, h);
    var t = new THREE.CanvasTexture(c); if (srgb !== false) t.encoding = THREE.sRGBEncoding; return t;
  }
  // Photo-studio lighting baked to an environment map: soft panels with feathered edges.
  function studio(renderer) {
    var env = new THREE.Scene();
    env.add(new THREE.Mesh(new THREE.BoxGeometry(80, 60, 80), new THREE.MeshBasicMaterial({ color: 0x141518, side: THREE.BackSide })));
    var feather = canvasTex(128, 128, function (x) {
      var im = x.createImageData(128, 128);
      for (var j = 0; j < 128; j++) for (var i = 0; i < 128; i++) {
        var u = Math.min(i, 127 - i) / 40, v = Math.min(j, 127 - j) / 40, a = Math.min(1, u) * Math.min(1, v); a = a * a * (3 - 2 * a);
        var q = (j * 128 + i) * 4; im.data[q] = im.data[q + 1] = im.data[q + 2] = 255; im.data[q + 3] = a * 255;
      }
      x.putImageData(im, 0, 0);
    }, false);
    function panel(w, h, col, k, p, look) {
      var m = new THREE.MeshBasicMaterial({ map: feather, transparent: true, side: THREE.DoubleSide, toneMapped: false }); m.color.set(col).multiplyScalar(k);
      var q = new THREE.Mesh(new THREE.PlaneGeometry(w, h), m); q.position.set(p[0], p[1], p[2]); q.lookAt(look[0], look[1], look[2]); env.add(q);
    }
    panel(46, 30, 0xffffff, 3.0, [-12, 28, 4], [0, 0, 0]);
    panel(26, 40, 0xfffaf4, 4.6, [-34, 10, 20], [0, 0, 0]);
    panel(7, 50, 0xdfe9ff, 7.0, [37, 6, -16], [0, 0, 0]);
    panel(44, 14, 0xffffff, 0.8, [-4, -20, 28], [0, 0, 0]);
    var pm = new THREE.PMREMGenerator(renderer), t = pm.fromScene(env, 0.02).texture; pm.dispose(); feather.dispose(); return t;
  }

  // ---------- models ----------
  // Every builder returns: open(a) moves the louver (a = 0 closed .. 0.5 open, 0.22 .. 0.78 while swinging),
  // emit() gives a particle's start and direction, plus framing for the camera and the haze.
  var BUILD = {};

  BUILD.portable = function (g, m, add) {
    var W = 17.9, D = 11.7, H = 31.3, y0 = 2.3, zb = -D / 2, zf = D / 2, kink = zb + 4.5, dropH = 2.75, lip = 1.55;
    var top = profile([[zb - 1, H], [kink, H], [zf - 0.15, H - dropH], [zf + 1, H - dropH - 0.42]], 0.55);
    var seam = function (z) { return top(z) - lip; };
    add(shellGeo({ w: W, d: D, r: 1.35, b: 0.1, bb: 0.3, top: function (z) { return seam(z) - 0.13; }, bot: function () { return y0; } }), m.shell);
    add(shellGeo({ w: W - 0.16, d: D - 0.16, r: 1.27, b: 0.02, bb: 0.02, top: function (z) { return seam(z) + 0.09; }, bot: function (z) { return seam(z) - 0.2; } }), m.chrome);
    // Cap with a real opening in its sloped face
    var th = Math.atan(dropH / (zf - 0.15 - kink)), hz0 = kink + 1.0, hz1 = zf - 1.15, hole = { x0: -7.05, x1: 7.05, z0: hz0, z1: hz1 };
    add(shellGeo({ w: W, d: D, r: 1.35, b: 0.42, bb: 0.07, rows: 56, top: top, bot: function (z) { return seam(z) + 0.09; }, hole: hole }), m.shell);
    add(wellGeo(hole, top, 2.4), m.cavity);
    var slope = new THREE.Group(); slope.position.set(0, top(hz0), hz0); slope.rotation.x = th; g.add(slope);
    var L = (hz1 - hz0) / Math.cos(th), i;
    for (i = 0; i < 5; i++) { var fin = add(slab(0.09, 1.9, L * 0.8, 0.03, 0.04), m.vane, slope); fin.position.set(-4.9 + i * 2.45, -1.35, L * 0.52); }
    for (i = 0; i < 3; i++) { var bar = add(slab(13.6, 0.5, 0.07, 0.025, 0.03), m.vane, slope); bar.rotation.x = 0.9; bar.position.set(0, -1.5, L * (0.25 + i * 0.27)); }
    // Flap: hinged along its upper edge, with stiffening ribs underneath
    var flap = new THREE.Group(); flap.position.set(0, 0.0, 0.06); slope.add(flap);
    var fg = slab(13.82, L - 0.26, 0.2, 0.06, 0.3); fg.rotateX(-PI / 2); fg.translate(0, -0.1, L / 2); add(fg, m.shell, flap).position.z = 0.02;
    [-5.4, -1.8, 1.8, 5.4].forEach(function (x) { var rb = add(slab(0.1, 0.55, L * 0.62, 0.03, 0.04), m.shell2, flap); rb.position.set(x, -0.42, L * 0.52); });
    var brace = add(slab(12.4, 0.12, 0.4, 0.04, 0.05), m.shell2, flap); brace.position.set(0, -0.62, L * 0.72);
    // Touch controls printed on the flat top, behind the slope
    var icons = new THREE.Group(); icons.position.set(0, H + 0.012, zb + 2.7); g.add(icons);
    [-6, -4.6, -3.2, -1.9, 1.9, 3.2, 4.6, 6].forEach(function (x, k) {
      var ic = new THREE.Mesh(k === 0 ? new THREE.RingGeometry(0.17, 0.25, 24) : new THREE.CircleGeometry(0.13, 20), m.led); ic.rotation.x = -PI / 2; ic.position.set(x, 0, 0); icons.add(ic);
    });
    var disp = new THREE.Mesh(new THREE.PlaneGeometry(3, 1.5), m.display); disp.rotation.x = -PI / 2; disp.position.set(0, 0.005, 0); icons.add(disp);
    // Side handles, sunk into the body
    [-1, 1].forEach(function (s) {
      var rim = add(slab(4.5, 1.75, 0.16, 0.06, 0.42), m.shell, g); rim.rotation.y = s * PI / 2; rim.position.set(s * (W / 2 + 0.0), 24.6, -1.2);
      var cup = add(slab(3.95, 1.25, 0.1, 0.03, 0.3), m.recess, g); cup.rotation.y = s * PI / 2; cup.position.set(s * (W / 2 + 0.05), 24.6, -1.2);
      var lipg = add(slab(3.9, 0.36, 0.08, 0.03, 0.12), m.shell2, g); lipg.rotation.y = s * PI / 2; lipg.position.set(s * (W / 2 + 0.075), 24.16, -1.2);
    });
    // Rear module, grille and the two ribbed hoses
    var mz = zb - 2.3;
    add(shellGeo({ w: 15.4, d: 4.6, r: 0.8, b: 0.3, bb: 0.2, top: function () { return 16.6; }, bot: function () { return y0 + 0.3; } }), m.shell2).position.z = mz;
    for (i = 0; i < 16; i++) { var sl = add(slab(11.6, 0.26, 0.1, 0.04, 0.1), m.recess, g, false); sl.position.set(0, 4.6 + i * 0.62, mz - 2.31); }
    var pts = [], len = 13.1; var hs = 25 * (FINE ? 8 : 6); for (i = 0; i <= hs; i++) { var yy = i / hs * len; pts.push(new THREE.Vector2(2.02 + 0.16 * (0.5 + 0.5 * Math.cos(yy * PI * 2 / 0.524)), yy)); }
    var hoseG = new THREE.LatheGeometry(pts, FINE ? 36 : 24), collar = new THREE.LatheGeometry([[1.95, 0], [2.24, 0], [2.31, 0.08], [2.31, 1.05], [2.24, 1.13], [1.95, 1.13]].map(function (p) { return new THREE.Vector2(p[0], p[1]); }), FINE ? 36 : 24);
    [-3.3, 3.3].forEach(function (x) {
      add(hoseG, m.hose).position.set(x, 16.9, mz);
      [16.6, 29.4].forEach(function (y) { add(collar, m.shell2).position.set(x, y, mz); });
      var lid = add(new THREE.CylinderGeometry(1.98, 1.98, 0.1, 40), m.recess); lid.position.set(x, 30.3, mz);
    });
    // Base and casters
    add(shellGeo({ w: W - 1.2, d: D - 1.2, r: 0.9, b: 0.05, bb: 0.05, top: function () { return y0 + 0.2; }, bot: function () { return y0 - 0.45; } }), m.dark);
    var wheel = new THREE.LatheGeometry([[0, -0.27], [0.86, -0.27], [0.98, -0.18], [0.98, 0.18], [0.86, 0.27], [0, 0.27]].map(function (p) { return new THREE.Vector2(p[0], p[1]); }), 18); wheel.rotateZ(PI / 2);
    [[-1, -1], [1, -1], [-1, 1], [1, 1]].forEach(function (p) {
      var x = p[0] * (W / 2 - 2.1), z = p[1] * (D / 2 - 1.9);
      add(new THREE.CylinderGeometry(0.72, 0.85, 0.55, 24), m.dark).position.set(x, y0 - 0.6, z);
      var fk = add(slab(1.5, 1.15, 0.9, 0.15, 0.3), m.dark); fk.position.set(x, 1.25, z - 0.1);
      [-0.38, 0.38].forEach(function (o) { add(wheel, m.rubber).position.set(x + o, 0.98, z - 0.3); });
    });
    var ang = 0;
    return {
      moving: [flap], ground: true, pivotZ: 0, baseRot: -0.6, sway: 0.28, shadow: [28, 24, -1.5], size: 1,
      open: function (a) { ang = a; flap.rotation.x = -a * 2.0; },
      emit: function (R) {
        var u = th - ang * 2.0 * 0.8 - 0.1;      // air follows the underside of the flap
        var f = L * (0.72 + R() * 0.3), up = Math.tan(ang * 2.0) * f * R() * 0.8;
        return { x: (R() - 0.5) * 12.4, y: top(hz0) - Math.sin(th) * f + up, z: hz0 + Math.cos(th) * f + 0.2, dy: Math.sin(0.95 - (0.5 - ang) * 0.9), dz: Math.cos(0.95 - (0.5 - ang) * 0.9) };
      },
      gravity: 1, spread: 1.15, fadeIn: 0.24,
      haze: { p: [0, H - 1.6, zf - 1.5], s: [17, 10], c: [0.5, 0] },
      cam: { off: [[0, 36, 112], [0, 19.5, -1.5]], on: [[0, 45, 59], [0, 28.2, 0]], product: [[0, 41, 100], [0, 17.8, -0.5]] }
    };
  };

  BUILD.window = function (g, m, add) {
    var W = 18.57, H = 12.63, i, j, F = 0;                       // F: front face plane (z)
    function faceGeo(o) { var q = shellGeo(o); q.rotateX(PI / 2); return q; } // footprint x / -y, height -> z
    var cy = H / 2, Y = function (y) { return cy - y; };         // world y -> shell z
    var hole = { x0: -8.72, x1: 8.72, z0: Y(11.8), z1: Y(9.0) }, flat = function () { return F; };
    // Moulded front
    var face = add(faceGeo({ w: W, d: H, r: 0.62, b: 0.3, bb: 0.05, top: flat, bot: function () { return -2.1; }, hole: hole, rows: 4 }), m.shell); face.position.y = cy;
    var well = add(function () { var q = wellGeo(hole, flat, 1.9); q.rotateX(PI / 2); return q; }(), m.cavity); well.position.y = cy;
    // Vertical vanes behind, horizontal slats in front. The slats close flush when the unit is off.
    for (i = 0; i < 15; i++) { var v = add(slab(0.09, 2.7, 0.9, 0.03, 0.04), m.vaneDark); v.rotation.y = i < 7 ? 0.35 : i > 7 ? -0.35 : 0; v.position.set(-8.05 + i * 1.15, 10.4, -1.15); }
    var slats = [], n = 5, sh = 2.8 / n;
    for (i = 0; i < n; i++) {
      var s = new THREE.Group(); s.position.set(0, 9.0 + sh * (i + 0.5), -0.16); g.add(s); slats.push(s);
      [-1, 1].forEach(function (side) { var b = add(slab(8.6, sh - 0.09, 0.14, 0.05, 0.1), m.shell, s); b.position.x = side * 4.35; });
    }
    var mull = add(slab(0.22, 2.8, 0.3, 0.05, 0.06), m.shell); mull.position.set(0, 10.4, -0.13);
    // Brushed control strip with touch icons and the display
    var strip = add(slab(17.5, 1.42, 0.16, 0.05, 0.16), m.brushed); strip.position.set(0, 8.14, F + 0.01);
    var led = function (x, y, r) { var q = new THREE.Mesh(new THREE.CircleGeometry(r, 18), m.led); q.position.set(x, y, F + 0.096); g.add(q); };
    [[3.0, 8.32], [3.0, 7.96], [4.1, 8.32], [4.1, 7.96], [6.0, 8.32], [6.0, 7.96], [7.1, 8.32]].forEach(function (p) { led(p[0], p[1], 0.075); });
    var pw = new THREE.Mesh(new THREE.RingGeometry(0.13, 0.19, 24), m.led); pw.position.set(-1.9, 8.14, F + 0.096); g.add(pw);
    var disp = new THREE.Mesh(new THREE.PlaneGeometry(2.4, 1.2), m.display); disp.position.set(0.55, 8.14, F + 0.1); g.add(disp);
    // Perforated intake panel: the holes are drawn at high resolution so they stay crisp and never shimmer
    var gw = 17.5, gh = 6.5;
    var frame = add(slab(gw + 0.14, gh + 0.14, 0.12, 0.03, 0.2), m.recess, g, false); frame.position.set(0, 0.76 + gh / 2, F - 0.045);
    var panel = add(slab(gw, gh, 0.2, 0.07, 0.18), m.shell, g); panel.position.set(0, 0.76 + gh / 2, F);
    var perf = new THREE.Mesh(new THREE.PlaneGeometry(gw - 0.36, gh - 0.36), m.perf); perf.position.set(0, 0.76 + gh / 2, F + 0.104); perf.receiveShadow = true; g.add(perf);
    // Steel cabinet
    var CW = 17.9, CH = 12.0, CD = 13.3, cz = -2.0 - CD / 2;
    var cab = add(shellGeo({ w: CW, d: CD, r: 0.35, b: 0.22, bb: 0.15, top: function () { return CH + 0.25; }, bot: function () { return 0.25; } }), m.steel); cab.position.z = cz;
    [-1, 1].forEach(function (sd) {
      for (i = 0; i < 2; i++) for (j = 0; j < 9; j++) {
        var q = add(slab(3.5, 0.24, 0.08, 0.03, 0.1), m.recess, g, false); q.rotation.y = sd * PI / 2; q.position.set(sd * (CW / 2 + 0.0), 3.3 + j * 0.62, -8.3 - i * 4.0);
        var hd = add(slab(3.5, 0.13, 0.2, 0.05, 0.06), m.steel, g, false); hd.rotation.y = sd * PI / 2; hd.position.set(sd * (CW / 2 + 0.06), 3.48 + j * 0.62, -8.3 - i * 4.0);
      }
    });
    for (i = 0; i < 3; i++) { var tv = add(slab(3.4, 0.26, 0.06, 0.02, 0.1), m.recess, g, false); tv.rotation.x = -PI / 2; tv.position.set(-4.6 + i * 4.6, CH + 0.25, -11.4); }
    // Condenser at the back
    var coil = new THREE.Mesh(new THREE.PlaneGeometry(CW - 1.6, CH - 1.7), m.coil); coil.rotation.y = PI; coil.position.set(0, CH / 2 + 0.25, cz - CD / 2 - 0.02); g.add(coil);
    var pitch = 0;
    return {
      moving: slats, ground: true, pivotZ: 4.6, baseRot: -0.5, sway: 0.24, shadow: [25, 23, -7], size: 0.56,
      open: function (a) { var f = a / 0.5; pitch = (0.5 - a) * 1.6; for (i = 0; i < n; i++) slats[i].rotation.x = Math.min(1, f) * 1.12 + (f > 1 ? (f - 1) * 0.5 : 0); },
      emit: function (R) { var u = 0.86 - pitch * 0.5; return { x: (R() - 0.5) * 16, y: 9.7 + R() * 1.9, z: 0.3, dy: Math.sin(u) + (R() - 0.5) * 0.1, dz: Math.cos(u) }; },
      gravity: 0.6, spread: 2.1, fadeIn: 0.3,
      haze: { p: [0, 10.2, 2], s: [20, 8], c: [0.5, 0.45] },
      cam: { off: [[0, 17, 66], [0, 6.4, 0]], on: [[0, 20, 53], [0, 8.0, 0.5]], product: [[0, 18, 54], [0, 5.9, 0]] }
    };
  };

  BUILD.wall = function (g, m, add) {
    var W = 36, H = 12.25, cy = H / 2, i, Y = function (y) { return cy - y; };
    function faceGeo(o) { var q = shellGeo(o); q.rotateX(PI / 2); return q; }
    // Front surface depth as a function of height: a slow crown, then the air outlet tucks back underneath
    var dep = profile([[Y(H + 1), 7.35], [Y(11.2), 7.75], [Y(9), 8.18], [Y(6.2), 8.36], [Y(3.4), 8.3], [Y(2.55), 8.1], [Y(0), 5.15], [Y(-1), 4.1]], 0.42);
    var y0 = 0.62, y1 = 2.36, hole = { x0: -15.1, x1: 15.1, z0: Y(y1), z1: Y(y0) };
    var body = add(faceGeo({ w: W, d: H, r: 0.95, b: 0.5, bb: 0.12, rows: 64, top: dep, bot: function () { return 0.35; }, hole: hole }), m.shell); body.position.y = cy;
    var well = add(function () { var q = wellGeo(hole, dep, 3.2); q.rotateX(PI / 2); return q; }(), m.cavity); well.position.y = cy;
    // Bright trim line where the panel meets the outlet
    var trim = add(slab(W - 1.1, 0.1, 0.1, 0.04, 0.05), m.chrome, g, false); trim.position.set(0, 2.62, dep(Y(2.62)) + 0.0);
    // Panel shut-lines
    [-1, 1].forEach(function (s) { var q = add(slab(0.05, 2.1, 0.05, 0.015, 0.02), m.recess, g, false); q.position.set(s * 15.18, 1.37, dep(Y(1.37)) - 0.0); q.rotation.x = 0.86; });
    // Vertical air vanes inside the outlet
    for (i = 0; i < 19; i++) { var v = add(slab(0.09, 1.8, 1.5, 0.03, 0.04), m.vane); v.position.set(-14.2 + i * 1.578, 1.62, 5.35); v.rotation.x = 0.2; }
    // Flap: hinged on its lower edge, it swings out and down
    var a = [dep(Y(y0)), y0], b = [dep(Y(y1)), y1], L = Math.hypot(b[0] - a[0], b[1] - a[1]), rest = Math.atan2(b[1] - a[1], b[0] - a[0]);
    var hinge = new THREE.Group(); hinge.position.set(0, a[1] + 0.03, a[0] + 0.02); g.add(hinge);
    var fg = slab(30.02, L - 0.1, 0.2, 0.07, 0.16); fg.rotateX(-PI / 2); fg.translate(0, -0.05, L / 2); add(fg, m.shell, hinge);
    var edge = slab(29.7, 0.07, 0.07, 0.025, 0.03); var eg = add(edge, m.chrome, hinge, false); eg.position.set(0, 0.055, 0.22);
    var inner = new THREE.Group(); g.add(inner); add(slab(29.2, 0.95, 0.1, 0.04, 0.05), m.vane, inner); inner.position.set(0, 1.55, 6.35);
    // Hidden display that glows through the panel, and a small receiver window
    var disp = new THREE.Mesh(new THREE.PlaneGeometry(4.4, 2.2), m.display); disp.position.set(0.4, 5.3, dep(Y(5.3)) + 0.03); g.add(disp);
    var dot = new THREE.Mesh(new THREE.CircleGeometry(0.2, 24), m.dot); dot.position.set(2.75, 5.3, dep(Y(5.3)) + 0.03); g.add(dot);
    var rx = add(slab(0.95, 0.62, 0.06, 0.025, 0.3), m.recess, g, false); rx.position.set(16.55, 1.45, dep(Y(1.45)) + 0.01); rx.rotation.x = 0.86;
    // Intake slots on top and the mounting plate behind
    for (i = 0; i < 26; i++) { var t = add(slab(0.78, 4.3, 0.06, 0.02, 0.12), m.recess, g, false); t.rotation.x = -PI / 2; t.position.set(-15.6 + i * 1.25, H + 0.0, 3.6); }
    add(slab(33.5, 10.2, 0.4, 0.08, 0.5), m.steel).position.set(0, cy, 0.2);
    [[-11, 9], [0, 9.6], [11, 9], [-11, 3.2], [11, 3.2]].forEach(function (p) { var q = add(slab(1.5, 0.5, 0.06, 0.02, 0.24), m.recess, g, false); q.position.set(p[0], p[1], -0.01); });
    var pipe = add(new THREE.CylinderGeometry(1.15, 1.15, 0.5, 32), m.dark); pipe.rotation.x = PI / 2; pipe.position.set(-13.6, 2.6, 0.0);
    var pitch = 0;
    return {
      moving: [hinge, inner], ground: false, pivotZ: -4.2, baseRot: -0.46, sway: 0.2, shadow: null, size: 0.92,
      open: function (q) { var ang = q <= 0.5 ? q / 0.5 * 1.12 : 1.12 + (q - 0.5) * 1.1; hinge.rotation.x = -rest + ang; pitch = rest - ang; inner.rotation.x = 1.35 - ang * 0.5; },
      emit: function (R) { var u = pitch - 0.42; return { x: (R() - 0.5) * 27, y: 0.9 + R() * 0.9, z: 7.4 + R() * 0.8, dy: Math.sin(u), dz: Math.cos(u) }; },
      gravity: 0.55, spread: 1.6, fadeIn: 0.15,
      haze: { p: [0, 1.4, 8.2], s: [36, 9], c: [0.5, 0.92] },
      cam: { off: [[0, 11, 104], [0, 4.6, 0]], on: [[0, 7.5, 86], [0, 2.7, 0]], product: [[0, 9, 92], [0, 4.2, 0]] }
    };
  };

  // ---------- batching ----------
  // Bakes every still part into one mesh per material, so a frame needs a handful of draws instead of ~130.
  // Groups in `moving` (flap, slats) stay separate and are batched within themselves.
  function batch(root, moving) {
    [root].concat(moving).forEach(function (base) {
      var sets = {}, gone = [], inv = new THREE.Matrix4(); base.updateWorldMatrix(true, true); inv.copy(base.matrixWorld).invert();
      (function walk(o) {
        if (o !== base && moving.indexOf(o) >= 0) return;
        if (o.isMesh && (o !== base) && !o.userData.live) { var id = o.material.uuid + (o.castShadow ? 1 : 0); (sets[id] = sets[id] || []).push(o); gone.push(o); }
        o.children.forEach(walk);
      })(base);
      var made = Object.keys(sets).map(function (id) {
        var L = sets[id], nv = 0, ni = 0; L.forEach(function (o) { var g = o.geometry; nv += g.attributes.position.count; ni += g.index ? g.index.count : g.attributes.position.count; });
        var P = new Float32Array(nv * 3), Q = new Float32Array(nv * 3), U = new Float32Array(nv * 2), I = nv > 65535 ? new Uint32Array(ni) : new Uint16Array(ni), v = 0, k = 0, mx = new THREE.Matrix4(), nm = new THREE.Matrix3(), t = new THREE.Vector3();
        L.forEach(function (o) {
          var g = o.geometry, p = g.attributes.position, n = g.attributes.normal, u = g.attributes.uv, i, c = p.count; mx.multiplyMatrices(inv, o.matrixWorld); nm.getNormalMatrix(mx);
          for (i = 0; i < c; i++) { t.fromBufferAttribute(p, i).applyMatrix4(mx).toArray(P, (v + i) * 3); t.fromBufferAttribute(n, i).applyMatrix3(nm).normalize().toArray(Q, (v + i) * 3); if (u) { U[(v + i) * 2] = u.getX(i); U[(v + i) * 2 + 1] = u.getY(i); } }
          if (g.index) for (i = 0; i < g.index.count; i++) I[k++] = v + g.index.getX(i); else for (i = 0; i < c; i++) I[k++] = v + i;
          v += c;
        });
        var G = new THREE.BufferGeometry(); G.setAttribute('position', new THREE.BufferAttribute(P, 3)); G.setAttribute('normal', new THREE.BufferAttribute(Q, 3)); G.setAttribute('uv', new THREE.BufferAttribute(U, 2)); G.setIndex(new THREE.BufferAttribute(I, 1));
        var M = new THREE.Mesh(G, L[0].material); M.castShadow = L[0].castShadow; M.receiveShadow = L[0].receiveShadow; return M;
      });
      gone.forEach(function (o) { o.parent.remove(o); o.geometry.dispose(); }); made.forEach(function (q) { base.add(q); });
    });
  }

  // ---------- engine ----------
  function create(canvas, opts) {
    opts = opts || {}; if (typeof opts === 'string') opts = { type: opts };
    var product = opts.view === 'product'; FINE = product;
    var type = BUILD[opts.type] ? opts.type : 'portable';
    var renderer = new THREE.WebGLRenderer({ canvas: canvas, antialias: true, alpha: true, powerPreference: 'low-power' });
    var W0 = canvas.clientWidth || 300, H0 = canvas.clientHeight || 250;
    renderer.setPixelRatio(opts.pixelRatio || Math.min(window.devicePixelRatio || 1, 2));
    renderer.setSize(W0, H0, false); renderer.setClearColor(0x000000, 0);
    renderer.outputEncoding = THREE.sRGBEncoding; renderer.toneMapping = THREE.ACESFilmicToneMapping; renderer.toneMappingExposure = 1.04;
    renderer.physicallyCorrectLights = true; renderer.shadowMap.enabled = true; renderer.shadowMap.type = THREE.PCFSoftShadowMap; renderer.shadowMap.autoUpdate = false;
    var aniso = Math.min(8, renderer.capabilities.getMaxAnisotropy());

    var scene = new THREE.Scene(); scene.environment = studio(renderer);
    var trash = [scene.environment];
    function std(o) { return new THREE.MeshStandardMaterial(o); }
    var m = {
      shell: std({ color: 0xf1f1ef, roughness: 0.42, envMapIntensity: 0.66 }),
      shell2: std({ color: 0xe6e6e4, roughness: 0.57, envMapIntensity: 0.6 }),
      chrome: std({ color: 0xc3c7cc, roughness: 0.16, metalness: 0.95, envMapIntensity: 1.25 }),
      steel: std({ color: 0xd9dadb, roughness: 0.5, metalness: 0.18, envMapIntensity: 0.6 }),
      cavity: std({ color: 0x0c0d0f, roughness: 0.85, side: THREE.DoubleSide, envMapIntensity: 0.35 }),
      recess: std({ color: 0x5d6064, roughness: 0.8, envMapIntensity: 0.4 }),
      vane: std({ color: 0x35373b, roughness: 0.6, envMapIntensity: 0.6 }),
      vaneDark: std({ color: 0x1b1c1f, roughness: 0.7, envMapIntensity: 0.4 }), dark: std({ color: 0x232427, roughness: 0.55 }), rubber: std({ color: 0x101012, roughness: 0.9 }),
      hose: std({ color: 0xe9e9e7, roughness: 0.55, envMapIntensity: 0.6 }),
      led: new THREE.MeshBasicMaterial({ color: type === 'window' ? 0xffffff : 0x8fb7c8, transparent: true, opacity: 0.9, toneMapped: false })
    };
    if (type === 'window') {
      var brush = canvasTex(1024, 64, function (x, w, h) {
        var gr = x.createLinearGradient(0, 0, w, 0); [[0, '#8d8f92'], [0.22, '#b9bbbe'], [0.5, '#96989b'], [0.78, '#bdbfc2'], [1, '#8b8d90']].forEach(function (s) { gr.addColorStop(s[0], s[1]); });
        x.fillStyle = gr; x.fillRect(0, 0, w, h); var s = 11;
        for (var j = 0; j < h; j++) { s = (s * 16807) % 2147483647; x.fillStyle = 'rgba(' + (s % 2 ? '255,255,255' : '0,0,0') + ',' + (s % 97) / 97 * 0.09 + ')'; x.fillRect(0, j, w, 1); }
      }); brush.wrapS = THREE.RepeatWrapping; brush.repeat.set(1 / 17.5, 1); brush.offset.set(0.5, 0);
      m.brushed = std({ map: brush, roughness: 0.34, metalness: 0.72, envMapIntensity: 0.95 });
      var perf = canvasTex(product ? 2048 : 1024, product ? 760 : 380, function (x, w, h) {
        x.fillStyle = '#ecece9'; x.fillRect(0, 0, w, h); var q = w / 2048, p = w / 60, r = p * 0.355, rowH = p * 0.866, rows = Math.floor(h / rowH), yo = (h - (rows - 1) * rowH) / 2;
        for (var j = 0; j < rows; j++) for (var i = 0; i < 60; i++) {
          var cx = p * (i + (j % 2 ? 0.75 : 0.25)), y = yo + j * rowH; if (cx < r || cx > w - r) continue;
          x.fillStyle = '#ffffff'; x.beginPath(); x.arc(cx, y + 1.6 * q, r + 0.6 * q, 0, 7); x.fill();
          x.fillStyle = '#9a9b9c'; x.beginPath(); x.arc(cx, y - 0.9 * q, r + 0.7 * q, 0, 7); x.fill();
          var gr = x.createLinearGradient(0, y - r, 0, y + r); gr.addColorStop(0, '#060607'); gr.addColorStop(1, '#2a2b2e');
          x.fillStyle = gr; x.beginPath(); x.arc(cx, y, r, 0, 7); x.fill();
        }
      }); perf.anisotropy = aniso;
      m.perf = std({ map: perf, roughness: 0.55, envMapIntensity: 0.6 });
      m.coil = std({ roughness: 0.6, metalness: 0.4, map: canvasTex(1024, 512, function (x, w, h) {
        x.fillStyle = '#4a4d51'; x.fillRect(0, 0, w, h); for (var i = 0; i < w; i += 6) { x.fillStyle = i % 12 ? '#777b80' : '#2d2f32'; x.fillRect(i, 0, 3, h); }
        x.fillStyle = '#c9cbcd'; for (i = 0; i <= 12; i++) x.fillRect(0, i * h / 12 - 2, w, 5); for (i = 0; i <= 8; i++) x.fillRect(i * w / 8 - 3, 0, 6, h);
      }) });
      trash.push(brush, perf, m.coil.map);
    }
    // The unit's own display
    var dc = document.createElement('canvas'); dc.width = 256; dc.height = 128; var dx = dc.getContext('2d'), dtex = new THREE.CanvasTexture(dc); dtex.encoding = THREE.sRGBEncoding; trash.push(dtex);
    m.display = new THREE.MeshBasicMaterial({ map: dtex, transparent: true, depthWrite: false, toneMapped: false });
    m.dot = new THREE.MeshBasicMaterial({ color: 0x35c9ea, transparent: true, toneMapped: false });
    var dispText = '70';
    function drawDisplay() {
      dx.clearRect(0, 0, 256, 128); dx.textAlign = 'center'; dx.textBaseline = 'middle'; dx.font = '500 92px Inter, "SF Pro Display", system-ui, sans-serif';
      var onWhite = type !== 'window'; dx.fillStyle = onWhite ? '#5fa9c0' : '#ffffff'; dx.shadowColor = onWhite ? 'rgba(120,215,240,0.9)' : 'rgba(255,255,255,0.9)'; dx.shadowBlur = onWhite ? 10 : 12;
      dx.fillText(dispText, 128, 68); dtex.needsUpdate = true;
    }

    // Lights
    var key = new THREE.DirectionalLight(0xfff5ea, 1.15), S = type === 'wall' ? 26 : 24;
    key.position.set(-44, 52, 34); key.castShadow = true; key.shadow.mapSize.set(product ? 2048 : 1024, product ? 2048 : 1024); key.shadow.radius = 3;
    var sc = key.shadow.camera; sc.left = -S; sc.right = S; sc.top = S; sc.bottom = -S; sc.near = 10; sc.far = 140; key.shadow.bias = -0.0005; key.shadow.normalBias = 0.035;
    scene.add(key);
    var soft = new THREE.PointLight(0xfffaf2, 2300, 0, 2); soft.position.set(-24, type === 'portable' ? 40 : 26, 40); scene.add(soft);   // falls off across the unit, so large faces keep a gradient
    var rim = new THREE.DirectionalLight(0xdbe6ff, 1.7); rim.position.set(34, 30, -34); scene.add(rim);
    scene.add(new THREE.HemisphereLight(0xffffff, 0x3a3a3e, 0.16));

    var ac = new THREE.Group(), g = new THREE.Group(); scene.add(ac); ac.add(g);
    function add(geo, mat, parent, cast) { var q = new THREE.Mesh(geo, mat); q.castShadow = cast !== false; q.receiveShadow = true; (parent || g).add(q); return q; }
    var M = BUILD[type](g, m, add); batch(g, M.moving); g.position.z = M.pivotZ;
    var target = type === 'portable' ? 15 : 6; key.target.position.set(0, target, 0); scene.add(key.target);

    if (M.ground) {
      var contactTex = canvasTex(128, 128, function (x) { var q = x.createRadialGradient(64, 64, 0, 64, 64, 64); q.addColorStop(0, 'rgba(0,0,0,0.85)'); q.addColorStop(0.55, 'rgba(0,0,0,0.45)'); q.addColorStop(1, 'rgba(0,0,0,0)'); x.fillStyle = q; x.fillRect(0, 0, 128, 128); });
      trash.push(contactTex);
      var contact = new THREE.Mesh(new THREE.PlaneGeometry(M.shadow[0], M.shadow[1]), new THREE.MeshBasicMaterial({ map: contactTex, transparent: true, depthWrite: false }));
      contact.rotation.x = -PI / 2; contact.position.set(0, 0.02, M.shadow[2]); g.add(contact);
      var catcher = new THREE.Mesh(new THREE.PlaneGeometry(160, 160), new THREE.ShadowMaterial({ opacity: 0.35 })); catcher.rotation.x = -PI / 2; catcher.receiveShadow = true; scene.add(catcher);
    }

    // Soft haze of moving air at the outlet
    var hazeTex = canvasTex(128, 128, function (x) { var q = x.createRadialGradient(64, 64, 2, 64, 64, 62); q.addColorStop(0, 'rgba(225,232,242,0.95)'); q.addColorStop(0.45, 'rgba(225,232,242,0.35)'); q.addColorStop(1, 'rgba(225,232,242,0)'); x.fillStyle = q; x.fillRect(0, 0, 128, 128); });
    trash.push(hazeTex);
    var hazeMat = new THREE.SpriteMaterial({ map: hazeTex, transparent: true, opacity: 0, depthWrite: false, blending: THREE.AdditiveBlending });
    var haze = new THREE.Sprite(hazeMat); haze.center.set(M.haze.c[0], M.haze.c[1]); haze.position.set(M.haze.p[0], M.haze.p[1], M.haze.p[2]); g.add(haze);

    // Mode particles: icy flakes (Cool), warm thermals (Heat), moisture dots (Dry), wind swooshes (Fan)
    function spriteTexture(w, h, draw) {
      var c = document.createElement('canvas'); c.width = w; c.height = h;
      var x = c.getContext('2d'); draw(x, w, h);
      var tx = new THREE.CanvasTexture(c); tx.encoding = THREE.sRGBEncoding; return tx;
    }
    var modeTex = [
      spriteTexture(64, 64, function (x) {
        x.translate(32, 32); x.strokeStyle = '#ffffff'; x.lineCap = 'round';
        x.shadowColor = 'rgba(190,235,255,1)'; x.shadowBlur = 6;
        for (var a = 0; a < 6; a++) {
          x.save(); x.rotate(a * Math.PI / 3);
          x.lineWidth = 3; x.beginPath(); x.moveTo(0, 0); x.lineTo(0, -24); x.stroke();
          x.lineWidth = 2; x.beginPath(); x.moveTo(0, -14); x.lineTo(-6, -20); x.moveTo(0, -14); x.lineTo(6, -20); x.stroke();
          x.restore();
        }
      }),
      null, // Heat draws from heatTex below
      spriteTexture(32, 32, function (x) {
        var g = x.createRadialGradient(16, 16, 0, 16, 16, 16);
        g.addColorStop(0, 'rgba(255,255,255,1)'); g.addColorStop(0.35, 'rgba(255,255,255,0.9)'); g.addColorStop(1, 'rgba(255,255,255,0)');
        x.fillStyle = g; x.fillRect(0, 0, 32, 32);
      }),
      spriteTexture(128, 64, function (x) {
        var g = x.createLinearGradient(0, 0, 128, 0);
        g.addColorStop(0, 'rgba(255,255,255,0)'); g.addColorStop(0.5, 'rgba(255,255,255,1)'); g.addColorStop(1, 'rgba(255,255,255,0)');
        x.strokeStyle = g; x.lineCap = 'round';
        [[30, 5], [44, 3]].forEach(function (l) {
          x.lineWidth = l[1]; x.beginPath();
          for (var px = 6; px <= 122; px += 2) { var y = l[0] + Math.sin(px / 17) * 10; if (px === 6) x.moveTo(px, y); else x.lineTo(px, y); }
          x.stroke();
        });
      })
    ];
    // Heat: three layers that read as warm air, all with a light red tint.
    //  ember  - tiny glowing motes with a pale core and rosy halo, rising fast and flickering
    //  ripple - thin heat-shimmer filaments whose wave travels while they rise
    //  plume  - big, faint rosy blooms of warm air that swell as they climb
    var heatTex = {
      ember: spriteTexture(32, 32, function (x) {
        var g = x.createRadialGradient(16, 16, 0, 16, 16, 16);
        g.addColorStop(0, 'rgba(255,236,228,1)'); g.addColorStop(0.2, 'rgba(255,170,150,0.95)');
        g.addColorStop(0.5, 'rgba(255,110,88,0.4)'); g.addColorStop(1, 'rgba(255,90,70,0)');
        x.fillStyle = g; x.fillRect(0, 0, 32, 32);
      }),
      plume: spriteTexture(64, 64, function (x) {
        var g = x.createRadialGradient(32, 32, 0, 32, 32, 32);
        g.addColorStop(0, 'rgba(255,255,255,1)'); g.addColorStop(0.4, 'rgba(255,255,255,0.45)'); g.addColorStop(1, 'rgba(255,255,255,0)');
        x.fillStyle = g; x.fillRect(0, 0, 64, 64);
      }),
      ripple: [0, 1, 2, 3].map(function (k) {
        return spriteTexture(32, 128, function (x) {
          var g = x.createLinearGradient(0, 0, 0, 128);
          g.addColorStop(0, 'rgba(255,255,255,0)'); g.addColorStop(0.3, 'rgba(255,255,255,1)');
          g.addColorStop(0.7, 'rgba(255,255,255,1)'); g.addColorStop(1, 'rgba(255,255,255,0)');
          x.strokeStyle = g; x.lineCap = 'round'; x.shadowColor = 'rgba(255,255,255,0.8)'; x.shadowBlur = 4;
          [[16, 2.2, 0, 5], [16, 1.1, 1.9, 3]].forEach(function (l) {
            x.lineWidth = l[1]; x.beginPath();
            for (var y = 4; y <= 124; y += 2) {
              // Amplitude swells toward the middle so the filament tapers at both ends.
              var a = l[3] * Math.sin(Math.PI * y / 128);
              var px = l[0] + Math.sin(y / 9 - k * Math.PI / 2 + l[2]) * a;
              if (y === 4) x.moveTo(px, y); else x.lineTo(px, y);
            }
            x.stroke();
          });
        });
      })
    };
    [modeTex[0], modeTex[2], modeTex[3], heatTex.ember, heatTex.plume].concat(heatTex.ripple).forEach(function (q) { trash.push(q); });
    var heatColor = { ember: 0xffffff, ripple: 0xff7a64, plume: 0xff5a44 };
    var modeColor = [0xd6f2ff, 0xffc6ba, 0xc4ecff, 0x3f8cff], modeRate = [9, 11, 11, 7], dotColor = [0x35c9ea, 0xff7452, 0x5aa8ff, 0x9fb3bd];
    var fanRate = [1.0, 0.45, 1.0, 1.8], fanSpeed = [1.0, 0.75, 1.0, 1.35];
    var mode = 0, fan = 0, spawnAcc = 0, pool = [], K = M.size;
    for (var pi = 0; pi < 84; pi++) {
      var sm = new THREE.SpriteMaterial({ map: modeTex[0], transparent: true, opacity: 0, depthWrite: false, blending: THREE.AdditiveBlending });
      var sp = new THREE.Sprite(sm); sp.visible = false; g.add(sp);
      pool.push({ s: sp, m: sm, alive: false, age: 0, life: 1, vx: 0, vy: 0, vz: 0, ay: 0, spin: 0, x0: 0, ph: 0, kind: 0, sub: '', amp: 0, wob: 0, sx: 1, sy: 1, peak: 1 });
    }
    function spawn() {
      var p = null, R = Math.random; for (var i = 0; i < pool.length; i++) if (!pool[i].alive) { p = pool[i]; break; } if (!p) return;
      var e = M.emit(R), fs = fanSpeed[fan], v, x = e.x, G = M.gravity;
      p.alive = true; p.age = 0; p.kind = mode; p.ph = R() * 6.28; p.sub = ''; p.m.map = modeTex[mode]; p.m.color.setHex(modeColor[mode]); p.m.rotation = 0; p.spin = 0; p.s.visible = true;
      if (mode === 0) { v = (3.0 + R() * 1.4) * fs; p.vx = (R() - 0.5) * 1.0; p.ay = -1.1 * G; p.spin = (R() - 0.5) * 2.2; p.life = 2.4 + R() * 0.8; p.sx = p.sy = 0.9 + R() * 0.8; p.peak = 0.85; p.m.rotation = R() * 6.28; }
      else if (mode === 1) {
        var r = R(); p.sub = r < 0.18 ? 'plume' : (r < 0.55 ? 'ripple' : 'ember'); p.m.map = p.sub === 'ripple' ? heatTex.ripple[0] : heatTex[p.sub]; p.m.color.setHex(heatColor[p.sub]);
        if (p.sub === 'plume') { v = (1.5 + R() * 0.6) * fs; p.vx = (R() - 0.5) * 0.4; p.ay = 1.3 * G; p.life = 2.4 + R() * 0.7; p.sx = 3.0 + R() * 1.6; p.sy = p.sx * 1.25; p.peak = 0.3; p.amp = 0.6; p.wob = 1.1; }
        else if (p.sub === 'ripple') { v = (2.3 + R()) * fs; p.vx = (R() - 0.5) * 0.3; p.ay = 1.8 * G; p.life = 1.6 + R() * 0.6; p.sx = 0.9 + R() * 0.4; p.sy = p.sx * 2.8; p.peak = 0.6; p.amp = 0.22; p.wob = 2.2; }
        else { v = (3.0 + R() * 1.5) * fs; p.vx = (R() - 0.5) * 0.9; p.ay = 2.6 * G; p.life = 1.3 + R() * 0.7; p.sx = p.sy = 0.2 + R() * 0.2; p.peak = 1; p.amp = 0.3; p.wob = 4.5 + R() * 2; }
      } else if (mode === 2) { v = (1.6 + R() * 0.9) * fs; p.vx = (R() - 0.5) * 0.9; p.ay = 0.25 * G; p.life = 2.6 + R() * 0.9; p.sx = p.sy = 0.32 + R() * 0.3; p.peak = 0.95; }
      else { var side = x >= 0 ? 1 : -1; v = (4.0 + R() * 1.4) * fs; p.vx = side * (0.6 + R() * 1.4); p.ay = 0.3 * G; p.life = 1.9 + R() * 0.6; p.sx = 2.6 + R() * 1.2; p.sy = p.sx * 0.5; p.peak = 0.95; p.m.rotation = -side * (0.2 + R() * 0.25) * (e.dy < -0.2 ? -1.6 : 1); }
      p.fi = M.fadeIn * (p.sub === 'plume' ? 1.7 : 1); if (p.sub === 'plume') p.peak = 0.26;   // stay faint until clear of the white housing
      // Sizes and speeds are tuned on the portable; K keeps them the same on screen for the closer cameras.
      p.sx *= K; p.sy *= K; p.amp *= K; v *= K * M.spread; p.vx *= K; p.ay *= K;
      p.vy = e.dy * v; p.vz = e.dz * v; p.x0 = x; p.s.position.set(x, e.y, e.z); p.s.scale.set(p.sx, p.sy, 1);
    }
    var hazeWarm = 0;
    function updateParticles(dt) {
      hazeWarm += ((mode === 1 && isOn ? 1 : 0) - hazeWarm) * Math.min(1, dt * 3); hazeMat.color.setRGB(1, 1 - 0.2 * hazeWarm, 1 - 0.26 * hazeWarm);
      if (isOn && !reduce && opts.air !== false) { spawnAcc += (louver > 0.08 ? modeRate[mode] * fanRate[fan] : 0) * dt; while (spawnAcc >= 1) { spawnAcc -= 1; spawn(); } } else spawnAcc = 0;
      for (var i = 0; i < pool.length; i++) {
        var p = pool[i]; if (!p.alive) continue; p.age += dt; var u = p.age / p.life;
        if (u >= 1) { p.alive = false; p.s.visible = false; p.m.opacity = 0; continue; }
        var q = p.s.position, flick = 1; p.vy += p.ay * dt; q.y += p.vy * dt; q.z += p.vz * dt;
        if (p.kind === 1) { p.x0 += p.vx * dt; q.x = p.x0 + Math.sin(p.age * p.wob + p.ph) * p.amp; } else q.x += p.vx * dt;
        if (p.kind === 0) p.m.rotation += p.spin * dt;
        if (p.kind === 2) { var sh = 1 - u * 0.6; p.s.scale.set(p.sx * sh, p.sy * sh, 1); }
        if (p.kind === 1) {
          if (p.sub === 'plume') p.s.scale.set(p.sx * (1 + u * 0.9), p.sy * (1 + u * 0.9), 1);
          else if (p.sub === 'ripple') { p.m.map = heatTex.ripple[Math.floor(p.age * 10 + p.ph) % 4]; p.s.scale.set(p.sx * (1 - u * 0.25), p.sy * (1 + u * 0.6), 1); }
          else { var s2 = 1 - u * 0.55; p.s.scale.set(p.sx * s2, p.sy * s2, 1); flick = 0.72 + 0.28 * Math.sin(p.age * 23 + p.ph * 3); }
        }
        if (p.kind === 3) p.s.scale.set(p.sx * (1 + u * 0.5), p.sy, 1);
        p.m.opacity = p.peak * (u < p.fi ? Math.pow(u / p.fi, 1.6) : (u > 0.68 ? (1 - u) / 0.32 : 1)) * flick;
      }
    }

    // Camera: eases between the "off" and "on" framings; product view holds one framing of the whole unit
    var camera = new THREE.PerspectiveCamera(26, W0 / H0, 1, 400), v3 = function (a) { return new THREE.Vector3(a[0], a[1], a[2]); };
    var A = product ? M.cam.product : M.cam.off, B = product ? M.cam.product : M.cam.on, cA = [v3(A[0]), v3(A[1])], cB = [v3(B[0]), v3(B[1])], look = new THREE.Vector3(), elev = 0;
    function placeCamera(c) {
      camera.position.lerpVectors(cA[0], cB[0], c); look.lerpVectors(cA[1], cB[1], c);
      if (elev) { var dv = camera.position.clone().sub(look), r = Math.hypot(dv.y, dv.z), t0 = Math.atan2(dv.y, dv.z) + elev; camera.position.set(dv.x, look.y + Math.sin(t0) * r, look.z + Math.cos(t0) * r); }
      camera.lookAt(look);
    }

    var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    var firstSet = true, t = 0, userRot = 0, velRot = 0, dragging = false, dragged = false, lastX = 0, lastY = 0, lastMove = 0, swayT = 0, swayA = 1;
    var isOn = true, louver = 0.5, ledLevel = 1, flowLevel = 1, swing = false, swingT = 0;
    function onDown(e) { dragging = dragged = true; velRot = 0; lastX = e.clientX; lastY = e.clientY; wake(); canvas.style.cursor = 'grabbing'; if (canvas.setPointerCapture) canvas.setPointerCapture(e.pointerId); }
    function onMove(e) {
      if (!dragging) return; var d = (e.clientX - lastX) * 0.012; userRot += d; velRot = Math.max(-1.8, Math.min(1.8, d * 60)); lastMove = performance.now(); lastX = e.clientX;
      if (product) { elev = Math.max(-0.45, Math.min(0.8, elev + (e.clientY - lastY) * 0.006)); placeCamera(camT); } lastY = e.clientY; if (still()) render();
    }
    function onUp() { dragging = false; if (performance.now() - lastMove > 60) velRot = 0;   // a gentle coast only after a flick
      canvas.style.cursor = 'grab'; }
    var EV = [['pointerdown', onDown], ['pointermove', onMove], ['pointerup', onUp], ['pointercancel', onUp]]; EV.forEach(function (e) { canvas.addEventListener(e[0], e[1]); });
    var ro = window.ResizeObserver ? new ResizeObserver(function () { var w = canvas.clientWidth, h = canvas.clientHeight; if (!w || !h) return; renderer.setSize(w, h, false); camera.aspect = w / h; camera.updateProjectionMatrix(); if (active) render(); }) : null;
    // Stop drawing while the canvas is scrolled out of view
    var seen = true, io = window.IntersectionObserver ? new IntersectionObserver(function (es) { var v = es[es.length - 1].isIntersecting; if (v === seen) return; seen = v; if (v) wake(); else halt(); }) : null; if (io) io.observe(canvas);

    // Power. On: half-turn spin while the camera pushes in; the louver opens at 60% of the push, then air flows.
    // Off: the louver closes, then the camera eases back out.
    var camT = 1, camFrom = 1, camTo = 1, camStart = -1, camDur = 1.1, camDelay = 0, spin = 0, spinStart = -1;
    function easeInOut(u) { return u < 0.5 ? 4 * u * u * u : 1 - Math.pow(-2 * u + 2, 3) / 2; }
    function startPower(on) { camFrom = camT; camTo = on ? 1 : 0; camStart = t; camDur = on ? 1.1 : 0.8; camDelay = on ? 0 : 0.22; if (on) { spinStart = t; spin = -PI; } else { spinStart = -1; spin = 0; } }
    function stepPower() {
      if (camStart >= 0) { var u = Math.min(1, Math.max(0, (t - camStart - camDelay) / camDur)); camT = camFrom + (camTo - camFrom) * easeInOut(u); if (u >= 1) camStart = -1; }
      if (spinStart >= 0) { var v = Math.min(1, t - spinStart); spin = -PI * Math.pow(1 - v, 3); if (v >= 1) { spinStart = -1; spin = 0; } }
      placeCamera(camT);
    }
    function ready() { return isOn && (camStart < 0 || camTo < 1 || (t - camStart) / camDur > 0.6); }
    function louverGoal() { return ready() ? (swing ? 0.5 + 0.28 * Math.sin(swingT * 0.9) : 0.5) : 0; }
    function render() {
      ac.rotation.y = M.baseRot + userRot + spin; M.open(louver);
      // The shadow map is redrawn only after a visible change of angle, not every frame
      if (Math.abs(ac.rotation.y - shRot) > 0.012 || Math.abs(louver - shLouver) > 0.012) { shRot = ac.rotation.y; shLouver = louver; renderer.shadowMap.needsUpdate = true; }
      m.led.opacity = 0.12 * (type === 'window' ? 1 : 0.6) + 0.83 * ledLevel; m.display.opacity = ledLevel; m.dot.opacity = ledLevel; m.dot.color.setHex(dotColor[mode]);
      hazeMat.opacity = opts.air === false ? 0 : (0.11 + 0.03 * Math.sin(t * 1.6)) * flowLevel; haze.scale.set(M.haze.s[0] + Math.sin(t * 0.9) * 0.8, M.haze.s[1] + Math.sin(t * 1.2) * 0.6, 1);
      renderer.render(scene, camera);
    }
    function advance(dt) {
      t += dt; var k = 1 - Math.pow(0.002, dt); stepPower();
      if (swing && ready()) swingT += dt;
      louver += (louverGoal() - louver) * k;
      ledLevel += ((isOn ? 1 : 0) - ledLevel) * k; flowLevel += ((ready() && louver > 0.2 ? 1 : 0) - flowLevel) * k;
      if (!dragged) { if (isOn) { swayT += dt; swayA += (1 - swayA) * Math.min(1, dt * 1.5); userRot = Math.sin(swayT * 0.45) * M.sway * swayA; } else { userRot += (0 - userRot) * Math.min(1, dt * 3); swayT = 0; swayA = 0; } } else if (!dragging && Math.abs(velRot) > 0.001) { userRot += velRot * dt; velRot *= Math.pow(0.02, dt); }
      updateParticles(dt);
    }
    /* Frame scheduling.
       60 fps  while something quick happens: power on/off, dragging, coasting.
       30 fps  while air drifts or the unit sways gently.
       0 fps   when the AC is off and settled, the popover is closed (setActive(false)), the page is hidden or the canvas is off screen.
       Low power (setLowPower(true), or the system's Reduce Motion): still pictures, redrawn only when a control changes. */
    var raf = 0, timer = 0, last = 0, active = true, low = !!opts.lowPower, dead = false, shRot = 9, shLouver = 9;
    function still() { return reduce || low; }
    function quick() { return dragging || camStart >= 0 || spinStart >= 0 || Math.abs(velRot) > 0.02 || Math.abs(louverGoal() - louver) > 0.02 && !swing; }
    function busy() {
      if (quick() || isOn && (opts.air !== false || !dragged)) return true;
      if (Math.abs(ledLevel - (isOn ? 1 : 0)) > 0.004 || flowLevel > 0.004 && !isOn || !dragged && !isOn && Math.abs(userRot) > 0.002) return true;
      for (var i = 0; i < pool.length; i++) if (pool[i].alive) return true; return false;
    }
    function wake() { if (dead || opts.manual || raf || timer || !active || !seen || document.hidden) return; if (still()) { settle(); return; } last = 0; raf = requestAnimationFrame(frame); }
    function halt() { cancelAnimationFrame(raf); clearTimeout(timer); raf = timer = 0; }
    function settle() { snap(isOn); flowLevel = 0; pool.forEach(function (p) { p.alive = false; p.s.visible = false; }); spin = 0; spinStart = camStart = -1; if (!dragged) userRot = 0; render(); }
    function frame(now) {
      raf = 0; if (!active || !seen || document.hidden || still()) return;
      var gap = quick() ? 1000 / 60 : 1000 / 30, since = last ? now - last : gap;
      if (since < gap - 3) { raf = requestAnimationFrame(frame); return; }          // 120 Hz screens: skip the in-between refreshes
      last = now; advance(Math.min(0.05, since / 1000)); render();
      if (!busy()) return;                                                          // settled: stop completely until something wakes it
      if (quick()) raf = requestAnimationFrame(frame);
      else timer = setTimeout(function () { timer = 0; raf = requestAnimationFrame(frame); }, 1000 / 30 - 12);   // sleep between frames, no idle callbacks
    }
    function onVis() { if (document.hidden) halt(); else wake(); }
    document.addEventListener('visibilitychange', onVis);
    function snap(on) { isOn = on; louver = on ? 0.5 : 0; ledLevel = on ? 1 : 0; flowLevel = on ? 1 : 0; camT = camFrom = camTo = on ? 1 : 0; camStart = spinStart = -1; spin = 0; placeCamera(camT); }

    drawDisplay(); if (document.fonts && document.fonts.ready) document.fonts.ready.then(drawDisplay);
    snap(true); if (ro) ro.observe(canvas);
    if (opts.manual) render(); else wake();

    function poke() { if (raf || timer || !active || opts.manual) return; if (still()) settle(); else if (busy()) wake(); else render(); }
    return {
      type: type,
      setMode: function (v) { v = Math.max(0, Math.min(3, v | 0)); if (v === mode) return; mode = v; poke(); },
      setFan: function (f) { fan = Math.max(0, Math.min(3, f | 0)); },
      setSwing: function (on) { swing = !!on && !reduce; },
      setDisplay: function (s) { s = String(s); if (s === dispText) return; dispText = s; drawDisplay(); poke(); },
      setOn: function (on) {
        on = !!on; if (firstSet) { firstSet = false; snap(on); render(); wake(); return; }
        if (on === isOn) return; if (still() || !active) { snap(on); if (active) settle(); return; } isOn = on; startPower(on); wake();
      },
      // Call setActive(false) when the popover closes and setActive(true) when it opens. A change made meanwhile is shown at once, not replayed.
      setActive: function (v) { v = !!v; if (v === active) return; active = v; if (v) { shRot = 9; render(); wake(); } else { halt(); snap(isOn); pool.forEach(function (p) { p.alive = false; p.s.visible = false; }); } },
      // For Low Power Mode or a warm Mac: a still picture that updates when a control changes.
      setLowPower: function (v) { v = !!v; if (v === low) return; low = v; halt(); if (low) { if (active) settle(); } else { flowLevel = isOn ? 1 : 0; wake(); } },
      step: function (dt, n) { for (var i = 0; i < (n || 1); i++) advance(dt); render(); },   // for captures and tests
      turn: function (r, e) { dragged = true; userRot = r - M.baseRot; elev = e || 0; placeCamera(camT); render(); },
      info: function () { return renderer.info.render; },
      dispose: function () {
        dead = true; halt(); document.removeEventListener('visibilitychange', onVis); if (ro) ro.disconnect(); if (io) io.disconnect(); EV.forEach(function (e) { canvas.removeEventListener(e[0], e[1]); });
        scene.traverse(function (o) { if (o.geometry) o.geometry.dispose(); }); Object.keys(m).forEach(function (q) { m[q].dispose(); }); pool.forEach(function (p) { p.m.dispose(); }); trash.forEach(function (q) { q.dispose(); }); renderer.dispose();
      }
    };
  }
  window.ACModels = { create: create, types: ['portable', 'window', 'wall'] };
  window.ACModel = { create: create };
})();
