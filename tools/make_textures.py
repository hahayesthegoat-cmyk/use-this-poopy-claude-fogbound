"""Paints Fogbound's tileable PBR textures (albedo, normal, roughness) into godot/textures/.

Everything is procedural and seamless (noise is filtered in frequency space, so it wraps).
Run: python3 tools/make_textures.py
"""
import os
import numpy as np
import cv2

OUT = os.path.join(os.path.dirname(__file__), "..", "godot", "textures")
os.makedirs(OUT, exist_ok=True)
rng = np.random.default_rng(11)


def noise(n, cyc, aniso=(1.0, 1.0), m=None):
    """Seamless noise, `cyc` = rough feature count across the tile. Returns 0..1."""
    m = m or n
    w = rng.standard_normal((m, n))
    fy = np.fft.fftfreq(m)[:, None] * m
    fx = np.fft.fftfreq(n)[None, :] * n
    r2 = (fx * aniso[0]) ** 2 + (fy * aniso[1]) ** 2
    f = np.exp(-r2 / (2 * cyc * cyc))
    out = np.real(np.fft.ifft2(np.fft.fft2(w) * f))
    out -= out.min()
    return out / out.max()


def fbm(n, cyc, octaves=5, aniso=(1.0, 1.0), m=None):
    acc = np.zeros((m or n, n))
    amp, tot = 1.0, 0.0
    for o in range(octaves):
        acc += noise(n, cyc * 2 ** o, aniso, m) * amp
        tot += amp
        amp *= 0.5
    return acc / tot


def lerp(a, b, t):
    t = t[..., None] if np.ndim(t) == 2 else t
    return a + (b - a) * t


def col(r, g, b):
    return np.array([r, g, b], dtype=np.float64)


def normal_from_height(h, strength):
    dx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * 0.5 * strength
    dy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * 0.5 * strength
    nx, ny, nz = -dx, dy, np.ones_like(h)  # OpenGL style (green = up), as Godot expects
    ln = np.sqrt(nx * nx + ny * ny + nz * nz)
    n = np.stack([nx / ln, ny / ln, nz / ln], -1)
    return ((n * 0.5 + 0.5) * 255).astype(np.uint8)


def save(name, albedo, height, rough, strength):
    a = np.clip(albedo, 0, 1)
    cv2.imwrite(f"{OUT}/{name}_albedo.png", (a[..., ::-1] * 255).astype(np.uint8))
    nm = normal_from_height(height, strength)
    cv2.imwrite(f"{OUT}/{name}_normal.png", nm[..., ::-1])
    cv2.imwrite(f"{OUT}/{name}_rough.png", (np.clip(rough, 0, 1) * 255).astype(np.uint8))
    print("wrote", name)


def cells(n, rows, cols, stagger=True, jitter_rows=False):
    """Brick-style cell layout. Returns cell id, distance to the nearest cell edge (px), local u,v."""
    y, x = np.mgrid[0:n, 0:n].astype(np.float64)
    ch, cw = n / rows, n / cols
    row = np.floor(y / ch)
    xs = x + (row % 2) * cw / 2 if stagger else x
    xs = np.mod(xs, n)
    c = np.floor(xs / cw)
    lu = xs - c * cw
    lv = y - row * ch
    d = np.minimum.reduce([lu, cw - lu, lv, ch - lv])
    cid = (row * cols + c).astype(int)
    return cid, d, lu / cw, lv / ch


# ------------------------------------------------------------------ brick (boundary walls)
def brick():
    n = 1024
    cid, d, u, v = cells(n, 12, 5)
    edge = fbm(n, 24) * 5
    mortar = np.clip((d + edge - 5.5) / 3.0, 0, 1)          # 0 mortar .. 1 brick
    per = rng.random(cid.max() + 1)
    per2 = rng.random(cid.max() + 1)
    base = lerp(col(0.42, 0.17, 0.12), col(0.55, 0.30, 0.2), per[cid])
    base = lerp(base, col(0.30, 0.22, 0.2), (per2[cid] > 0.85) * 0.7)
    grain = fbm(n, 40)
    base = base * (0.78 + 0.4 * grain)[..., None]
    grime = fbm(n, 3)
    base = lerp(base, col(0.12, 0.11, 0.1), np.clip(grime * 1.6 - 0.75, 0, 0.6))
    mort = col(0.42, 0.4, 0.36) * (0.8 + 0.3 * fbm(n, 60))[..., None]
    alb = lerp(mort, base, mortar)
    chips = np.clip(fbm(n, 30) * 2.2 - 1.45, 0, 1)
    height = mortar * (0.85 + 0.15 * np.clip(d / 18, 0, 1)) - chips * 0.4 + grain * 0.12
    alb = lerp(alb, alb * 0.7, chips)
    rough = 0.82 + 0.12 * (1 - mortar) + 0.05 * grain
    save("brick", alb, height, rough, 6.0)


# ------------------------------------------------------------------ stone blocks (jungle gym walls)
def stone():
    n = 1024
    cid, d, u, v = cells(n, 8, 4)
    edge = fbm(n, 18) * 9
    gap = np.clip((d + edge - 6) / 4.0, 0, 1)
    per = rng.random(cid.max() + 1)
    big = fbm(n, 6)
    fine = fbm(n, 70)
    base = lerp(col(0.33, 0.33, 0.31), col(0.5, 0.48, 0.44), per[cid] * 0.7 + big * 0.3)
    base = base * (0.8 + 0.35 * fine)[..., None]
    # cracks: thin ridges of noise
    rn = np.abs(noise(n, 10) - 0.5)
    crack = np.clip(1 - rn / 0.012, 0, 1) * (noise(n, 4) > 0.55)
    # moss + damp stains
    moss = np.clip(fbm(n, 5) * 2.0 - 1.05, 0, 1)
    base = lerp(base, col(0.16, 0.22, 0.1), moss * 0.85)
    stain = np.clip(fbm(n, 3, aniso=(0.35, 1.0)) * 1.8 - 0.9, 0, 0.55)
    base = lerp(base, col(0.1, 0.1, 0.09), stain)
    alb = lerp(col(0.14, 0.14, 0.13), base, gap)
    alb = lerp(alb, col(0.06, 0.06, 0.06), crack)
    chips = np.clip(fbm(n, 22) * 2.4 - 1.55, 0, 1) * gap
    height = gap * (0.8 + 0.2 * np.clip(d / 25, 0, 1)) + fine * 0.15 + big * 0.1 - crack * 0.3 - chips * 0.35
    rough = 0.88 - moss * 0.1 + 0.08 * (1 - gap)
    save("stone", alb, height, rough, 5.0)


# ------------------------------------------------------------------ weathered wood planks (shack, roof)
def wood():
    n = 1024
    planks = 10
    y, x = np.mgrid[0:n, 0:n].astype(np.float64)
    pw = n / planks
    p = np.floor(x / pw).astype(int)
    lu = x - p * pw
    # each plank has an end seam somewhere along its length
    cut = rng.random(planks) * n
    vv = np.mod(y - cut[p], n)
    plank_id = p * 2 + (vv > n * (0.35 + 0.3 * rng.random(planks))[p])
    seam = np.minimum(lu, pw - lu)
    endseam = np.minimum(vv, n - vv)
    gap = np.clip((np.minimum(seam, endseam) - 2.5) / 2.5, 0, 1)
    grain = fbm(n, 60, aniso=(0.04, 1.0))
    rings = 0.5 + 0.5 * np.sin(grain * 40 + x * 0.05)
    per = rng.random(planks * 2 + 2)
    base = lerp(col(0.36, 0.3, 0.24), col(0.52, 0.44, 0.34), per[plank_id])
    base = base * (0.75 + 0.3 * rings * 0.6 + 0.25 * grain)[..., None]
    grey = fbm(n, 4)
    base = lerp(base, col(0.4, 0.4, 0.38), np.clip(grey * 1.5 - 0.5, 0, 0.6))
    rot = np.clip(fbm(n, 6) * 2 - 1.15, 0, 0.6)
    base = lerp(base, col(0.14, 0.1, 0.07), rot)
    alb = lerp(col(0.05, 0.04, 0.03), base, gap)
    # nail heads near plank ends
    for i in range(planks):
        for yy in (cut[i] + 14, cut[i] - 14):
            for xx in (i * pw + pw * 0.3, i * pw + pw * 0.7):
                cv2.circle(alb, (int(xx) % n, int(yy) % n), 3, (0.08, 0.07, 0.06), -1, cv2.LINE_AA)
    height = gap * (0.7 + grain * 0.3) + rings * 0.06 - rot * 0.2
    rough = 0.85 + 0.1 * grain
    save("wood", alb, height, rough, 4.0)


# ------------------------------------------------------------------ forest ground
def ground():
    n = 1024
    big = fbm(n, 4)
    mid = fbm(n, 16)
    fine = fbm(n, 90)
    dirt = lerp(col(0.2, 0.16, 0.11), col(0.31, 0.25, 0.17), mid)
    grassm = np.clip(big * 2.4 - 0.95 + (mid - 0.5) * 0.6, 0, 1)
    grass = lerp(col(0.13, 0.17, 0.08), col(0.22, 0.25, 0.12), fine)
    alb = lerp(dirt, grass, grassm)
    # leaf litter / pine needles
    needles = fbm(n, 120, aniso=(1.0, 0.25))
    alb = lerp(alb, col(0.3, 0.2, 0.1), np.clip(needles * 3 - 2.0, 0, 1) * (1 - grassm) * 0.8)
    alb = alb * (0.8 + 0.35 * fine)[..., None]
    height = mid * 0.4 + fine * 0.35
    # pebbles
    peb = np.zeros((n, n))
    for _ in range(420):
        cx, cy = rng.integers(0, n, 2)
        r = rng.uniform(2, 7)
        for ox in (-n, 0, n):
            for oy in (-n, 0, n):
                cv2.ellipse(peb, (int(cx + ox), int(cy + oy)), (int(r * 1.3), int(r)), rng.uniform(0, 180), 0, 360, 1.0, -1, cv2.LINE_AA)
    peb = cv2.GaussianBlur(peb, (0, 0), 1.2)
    pcol = col(0.36, 0.34, 0.31) * (0.75 + 0.4 * rng.random())
    alb = lerp(alb, pcol, np.clip(peb * (1 - grassm * 0.7), 0, 1))
    height = height + peb * 0.6
    rough = 0.95 - peb * 0.15
    save("ground", alb, height, rough, 5.0)


# ------------------------------------------------------------------ bark
def bark():
    n = 512
    f = fbm(n, 5, aniso=(0.12, 1.0))
    ridge = 1 - np.abs(f - 0.5) * 2
    ridge = ridge ** 3
    alb = lerp(col(0.1, 0.075, 0.055), col(0.3, 0.24, 0.19), ridge)
    lich = np.clip(fbm(n, 5) * 2 - 1.1, 0, 0.5)
    alb = lerp(alb, col(0.32, 0.36, 0.28), lich)
    save("bark", alb, ridge, 0.92 + 0 * ridge, 6.0)


# ------------------------------------------------------------------ painted metal with rust (generator)
def metal():
    n = 512
    paint = col(0.2, 0.3, 0.27) * (0.85 + 0.2 * fbm(n, 20))[..., None]
    rustm = np.clip(fbm(n, 6) * 2.4 - 1.2 + fbm(n, 40) * 0.4 - 0.2, 0, 1)
    rust = lerp(col(0.3, 0.12, 0.05), col(0.55, 0.28, 0.1), fbm(n, 60))
    alb = lerp(paint, rust, rustm)
    scratch = np.zeros((n, n))
    for _ in range(140):
        x, y = rng.integers(0, n, 2)
        a = rng.uniform(0, np.pi)
        L = rng.uniform(8, 50)
        cv2.line(scratch, (int(x), int(y)), (int(x + np.cos(a) * L), int(y + np.sin(a) * L)), 1.0, 1, cv2.LINE_AA)
    alb = lerp(alb, col(0.55, 0.55, 0.52), scratch * 0.7 * (1 - rustm))
    streak = np.clip(fbm(n, 8, aniso=(0.1, 1.0)) * 1.8 - 0.8, 0, 0.5)
    alb = lerp(alb, col(0.08, 0.07, 0.06), streak)
    height = rustm * 0.6 + fbm(n, 80) * rustm * 0.4 - scratch * 0.2
    rough = 0.45 + rustm * 0.45
    save("metal", alb, height, rough, 3.0)


def rust():
    n = 512
    a = fbm(n, 30)
    alb = lerp(col(0.22, 0.09, 0.04), col(0.55, 0.27, 0.1), a)
    alb = lerp(alb, col(0.1, 0.06, 0.04), np.clip(fbm(n, 6) * 2 - 1.1, 0, 0.7))
    save("rust", alb, a, 0.8 + 0.15 * a, 4.0)


# ------------------------------------------------------------------ pine needles
def needles():
    n = 512
    acc = np.zeros((n, n))
    for ang in (0.0, 0.7, -0.7):
        s = fbm(n, 90, aniso=(1.0, 0.08), octaves=3)
        M = cv2.getRotationMatrix2D((n / 2, n / 2), np.degrees(ang), 1.0)
        acc += cv2.warpAffine(s, M, (n, n), borderMode=cv2.BORDER_WRAP)
    acc /= 3
    big = fbm(n, 5)
    alb = lerp(col(0.05, 0.1, 0.05), col(0.17, 0.27, 0.13), np.clip(acc * 1.6 - 0.3, 0, 1))
    alb = lerp(alb, alb * col(1.2, 1.0, 0.8), big)
    save("needles", alb, acc, 0.85 + 0 * acc, 4.0)


if __name__ == "__main__":
    brick(); stone(); wood(); ground(); bark(); metal(); rust(); needles()
