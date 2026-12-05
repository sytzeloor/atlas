import json, struct, sys
# Usage: python3 scripts/pack-coastlines.py ne_10m_land.geojson,ne_10m_admin_0_boundary_lines_land.geojson,ne_10m_lakes.geojson Atlas/Resources/coast10m.bin 0.002
src, out, tol = sys.argv[1], sys.argv[2], float(sys.argv[3])

def rings(path, polygons):
    fc = json.load(open(path))
    out = []
    for f in fc["features"]:
        g = f["geometry"]
        if not g: continue
        t, c = g["type"], g["coordinates"]
        if t == "Polygon": out += c
        elif t == "MultiPolygon": out += [r for p in c for r in p]
        elif t == "LineString": out.append(c)
        elif t == "MultiLineString": out += c
    return out

def simplify(pts, tol):
    # Douglas-Peucker, iterative.
    if len(pts) < 3 or tol <= 0: return pts
    keep = [False] * len(pts); keep[0] = keep[-1] = True
    stack = [(0, len(pts) - 1)]
    while stack:
        a, b = stack.pop()
        ax, ay = pts[a]; bx, by = pts[b]
        dx, dy = bx - ax, by - ay; L = (dx * dx + dy * dy) ** 0.5
        best, idx = -1, -1
        for i in range(a + 1, b):
            px, py = pts[i]
            d = abs(dy * (px - ax) - dx * (py - ay)) / L if L > 0 else ((px - ax) ** 2 + (py - ay) ** 2) ** 0.5
            if d > best: best, idx = d, i
        if best > tol:
            keep[idx] = True; stack += [(a, idx), (idx, b)]
    return [p for p, k in zip(pts, keep) if k]

layers = [rings(p, True) for p in src.split(",")]
total = 0
with open(out, "wb") as f:
    f.write(b"ATL1"); f.write(struct.pack("<I", len(layers)))
    for rs in layers:
        rs = [simplify([(p[0], p[1]) for p in r], tol) for r in rs]
        rs = [r for r in rs if len(r) > 1]
        f.write(struct.pack("<I", len(rs)))
        for r in rs:
            f.write(struct.pack("<I", len(r)))
            f.write(struct.pack("<%df" % (2 * len(r)), *[v for p in r for v in p]))
            total += len(r)
print("points", total)
