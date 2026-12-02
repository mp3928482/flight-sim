#!/usr/bin/env python3
"""Bakes OpenStreetMap land cover, roads and map labels for the flight sim.

The game reads the output from data/osm/ at start-up, so it never needs the network
for land cover. Re-run this to cover a different area or to pick up newer OSM data.

    curl -LO https://download.geofabrik.de/europe/switzerland-latest.osm.pbf
    uv run --with osmium --with numpy --with pillow tools/osm_bake.py switzerland-latest.osm.pbf

Optional: --bbox SOUTH,WEST,NORTH,EAST (degrees). The default covers the Bernese
Oberland from Thun to Meiringen and the Jungfrau.

Output (all positions are Web Mercator pixels at ZOOM, relative to x0/y0):
  osm.json        grid size and position, line index, places, peaks, lake names
  landcover.bin   gzip of one byte per pixel: land-cover class, + 128 where a road or railway runs
  lines.bin       float32 x, y pairs for every road and railway (see the "lines" index)

Map data © OpenStreetMap contributors, available under the Open Database License (ODbL).
"""

import argparse
import datetime
import gzip
import json
import math
import os
import sys

import numpy as np
import osmium
from PIL import Image, ImageDraw

ZOOM = 14  # about 6.6 m per pixel at 46.7° N

# Land-cover classes (the byte values in landcover.bin). Keep in sync with scripts/land_cover.gd.
NONE, MEADOW, FARMLAND, FOREST, RESIDENTIAL, INDUSTRIAL, WATER, ROCK, GLACIER, ORCHARD, FARMYARD, SCRUB = range(12)
ROAD_BIT = 128

AREA_TAGS = {
    ("landuse", "meadow"): MEADOW,
    ("landuse", "grass"): MEADOW,
    ("landuse", "village_green"): MEADOW,
    ("natural", "grassland"): MEADOW,
    ("landuse", "farmland"): FARMLAND,
    ("landuse", "orchard"): ORCHARD,
    ("landuse", "vineyard"): ORCHARD,
    ("landuse", "allotments"): ORCHARD,
    ("landuse", "plant_nursery"): ORCHARD,
    ("natural", "scrub"): SCRUB,
    ("natural", "heath"): SCRUB,
    ("landuse", "farmyard"): FARMYARD,
    ("landuse", "residential"): RESIDENTIAL,
    ("landuse", "industrial"): INDUSTRIAL,
    ("landuse", "commercial"): INDUSTRIAL,
    ("landuse", "retail"): INDUSTRIAL,
    ("landuse", "railway"): INDUSTRIAL,
    ("landuse", "forest"): FOREST,
    ("natural", "wood"): FOREST,
    ("natural", "bare_rock"): ROCK,
    ("natural", "scree"): ROCK,
    ("natural", "shingle"): ROCK,
    ("landuse", "quarry"): ROCK,
    ("natural", "glacier"): GLACIER,
    ("natural", "water"): WATER,
    ("waterway", "riverbank"): WATER,
    ("landuse", "reservoir"): WATER,
    ("landuse", "basin"): WATER,
}
# Later classes paint over earlier ones.
DRAW_ORDER = [MEADOW, FARMLAND, ORCHARD, SCRUB, FARMYARD, RESIDENTIAL, INDUSTRIAL, FOREST, ROCK, GLACIER, WATER]

# Line kinds (keep in sync with scripts/land_cover.gd) and their width in metres.
ROAD_KINDS = {
    "motorway": 0, "trunk": 1, "primary": 2, "secondary": 3, "tertiary": 4,
    "unclassified": 5, "residential": 5, "living_street": 5,
    "motorway_link": 7, "trunk_link": 7, "primary_link": 7, "secondary_link": 7,
}
RAIL_KIND = 6
LINE_WIDTH = {0: 22.0, 1: 13.0, 2: 9.0, 3: 7.5, 4: 6.5, 5: 5.0, 6: 4.0, 7: 6.0}
RIVER_WIDTH = {"river": 18.0, "canal": 10.0}


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("pbf")
    ap.add_argument("--bbox", default="46.50,7.55,46.84,8.28")
    ap.add_argument("--out", default=os.path.join(os.path.dirname(__file__), "..", "data", "osm"))
    args = ap.parse_args()
    south, west, north, east = (float(v) for v in args.bbox.split(","))

    world = 256.0 * 2 ** ZOOM

    def merc(lon: float, lat: float) -> tuple[float, float]:
        lr = math.radians(lat)
        return ((lon + 180.0) / 360.0 * world,
                (1.0 - math.log(math.tan(lr) + 1.0 / math.cos(lr)) / math.pi) / 2.0 * world)

    gx0, gy0 = (math.floor(v) for v in merc(west, north))
    gx1, gy1 = (math.ceil(v) for v in merc(east, south))
    w, h = gx1 - gx0, gy1 - gy0
    lat_mid = math.radians((south + north) / 2)
    m_per_px = 156543.03392 * math.cos(lat_mid) / 2 ** ZOOM
    print(f"grid {w} x {h} px at {m_per_px:.2f} m/px ({w * m_per_px / 1000:.1f} x {h * m_per_px / 1000:.1f} km)")

    def local(loc) -> tuple[float, float]:
        x, y = merc(loc.lon, loc.lat)
        return x - gx0, y - gy0

    def inside(pts: list) -> bool:
        xs = [p[0] for p in pts]
        ys = [p[1] for p in pts]
        return max(xs) >= 0 and min(xs) < w and max(ys) >= 0 and min(ys) < h

    areas = {c: [] for c in DRAW_ORDER}  # class -> [(outer, [inners])]
    rivers = []      # (points, width px)
    lines = []       # (kind, bridge, points)
    places = []
    peaks = []
    lakes = []

    keys = ("landuse", "natural", "waterway", "highway", "railway", "place")
    fp = (osmium.FileProcessor(args.pbf)
          .with_locations()
          .with_areas(osmium.filter.KeyFilter("landuse", "natural", "waterway"))
          .with_filter(osmium.filter.KeyFilter(*keys)))
    seen = 0
    for o in fp:
        seen += 1
        if seen % 500000 == 0:
            print(f"  {seen} objects…", file=sys.stderr)
        tags = o.tags
        if o.is_area():
            cls = None
            for k in ("natural", "waterway", "landuse"):
                v = tags.get(k)
                if v is not None and (k, v) in AREA_TAGS:
                    cls = AREA_TAGS[(k, v)]
                    break
            if cls is None:
                continue
            try:
                for outer in o.outer_rings():
                    pts = [local(n.location) for n in outer]
                    if len(pts) < 3 or not inside(pts):
                        continue
                    inners = [[local(n.location) for n in inner] for inner in o.inner_rings(outer)]
                    areas[cls].append((pts, inners))
                    if cls == WATER and "name" in tags:
                        a = 0.5 * abs(sum(pts[i - 1][0] * p[1] - p[0] * pts[i - 1][1] for i, p in enumerate(pts)))
                        if a * m_per_px * m_per_px > 1.5e6:  # lakes over 1.5 km²
                            cx = sum(p[0] for p in pts) / len(pts)
                            cy = sum(p[1] for p in pts) / len(pts)
                            lakes.append([tags["name"], round(cx, 1), round(cy, 1)])
            except osmium.InvalidLocationError:
                continue
        elif o.is_way():
            if tags.get("tunnel", "no") not in ("no",) or tags.get("covered") == "yes" or tags.get("area") == "yes":
                continue
            kind = None
            hw = tags.get("highway")
            rw = tags.get("railway")
            ww = tags.get("waterway")
            if hw in ROAD_KINDS:
                kind = ROAD_KINDS[hw]
            elif rw in ("rail", "narrow_gauge") and tags.get("service") is None:
                kind = RAIL_KIND
            elif ww in RIVER_WIDTH:
                pass
            else:
                continue
            try:
                pts = [local(n.location) for n in o.nodes]
            except osmium.InvalidLocationError:
                continue
            if len(pts) < 2 or not inside(pts):
                continue
            if kind is None:
                try:
                    width = float(tags.get("width", "").split()[0])
                except (ValueError, IndexError):
                    width = RIVER_WIDTH[ww]
                rivers.append((pts, max(width, 6.0) / m_per_px))
            else:
                bridge = 1 if tags.get("bridge", "no") != "no" else 0
                lines.append((kind, bridge, pts))
        elif o.is_node():
            loc = o.location
            if not loc.valid():
                continue
            x, y = local(loc)
            if not (0 <= x < w and 0 <= y < h):
                continue
            name = tags.get("name")
            if not name:
                continue
            place = tags.get("place")
            if place in ("city", "town", "village"):
                places.append([name, round(x, 1), round(y, 1), ["city", "town", "village"].index(place)])
            elif tags.get("natural") == "peak":
                try:
                    ele = float(tags.get("ele", "").replace("m", "").strip())
                except ValueError:
                    continue
                if ele >= 1800.0:
                    peaks.append([name, round(x, 1), round(y, 1), round(ele)])

    print(f"{seen} objects read; areas: " + ", ".join(f"{c}={len(areas[c])}" for c in DRAW_ORDER))
    print(f"{len(lines)} roads/railways, {len(rivers)} rivers, {len(places)} places, {len(peaks)} peaks, {len(lakes)} lakes")

    grid = np.zeros((h, w), dtype=np.uint8)
    for cls in DRAW_ORDER:
        mask = Image.new("1", (w, h), 0)
        d = ImageDraw.Draw(mask)
        for outer, inners in areas[cls]:
            d.polygon(outer, fill=1)
            for inner in inners:
                if len(inner) >= 3:
                    d.polygon(inner, fill=0)
        if cls == WATER:
            for pts, width in rivers:
                d.line(pts, fill=1, width=max(1, round(width)), joint="curve")
        grid[np.asarray(mask, dtype=bool)] = cls

    roads = Image.new("1", (w, h), 0)
    d = ImageDraw.Draw(roads)
    for kind, _bridge, pts in lines:
        d.line(pts, fill=1, width=max(1, round(LINE_WIDTH[kind] / m_per_px)), joint="curve")
    grid[np.asarray(roads, dtype=bool)] |= ROAD_BIT

    os.makedirs(args.out, exist_ok=True)
    with gzip.open(os.path.join(args.out, "landcover.bin"), "wb", compresslevel=9) as f:
        f.write(grid.tobytes())

    index = []
    coords = []
    for kind, bridge, pts in lines:
        index.append([kind, len(coords) // 2, len(pts), bridge])
        for x, y in pts:
            coords += [x, y]
    np.asarray(coords, dtype="<f4").tofile(os.path.join(args.out, "lines.bin"))

    meta = {
        "attribution": "Map data © OpenStreetMap contributors (ODbL)",
        "source": os.path.basename(args.pbf),
        "baked": datetime.date.today().isoformat(),
        "bbox": [south, west, north, east],
        "zoom": ZOOM, "x0": gx0, "y0": gy0, "w": w, "h": h,
        "lines": index,
        "places": places,
        "peaks": peaks,
        "lakes": lakes,
    }
    with open(os.path.join(args.out, "osm.json"), "w", encoding="utf-8") as f:
        json.dump(meta, f, ensure_ascii=False, separators=(",", ":"))

    counts = np.bincount((grid & 127).ravel(), minlength=12) / grid.size * 100
    print("cover %: " + ", ".join(f"{c}:{counts[c]:.1f}" for c in range(12)))
    print(f"roads: {(grid >= ROAD_BIT).mean() * 100:.1f}% of pixels")
    for n in ("landcover.bin", "lines.bin", "osm.json"):
        print(f"  {n}: {os.path.getsize(os.path.join(args.out, n)) / 1e6:.1f} MB")


if __name__ == "__main__":
    main()
