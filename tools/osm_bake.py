#!/usr/bin/env python3
"""Bakes OpenStreetMap land cover, roads and map labels for the flight sim.

The game reads the output from data/osm/ at start-up, so it never needs the network
for land cover. Re-run this to cover a different area or to pick up newer OSM data.

    curl -LO https://download.geofabrik.de/europe/switzerland-latest.osm.pbf
    uv run --with osmium --with numpy --with pillow tools/osm_bake.py switzerland-latest.osm.pbf

Each location in data/locations/<id>/ has its own bake in an osm/ folder there:

    uv run --with osmium --with numpy --with pillow tools/osm_bake.py switzerland-latest.osm.pbf \
        --bbox 46.50,7.55,46.84,8.28 --out data/locations/alps/osm
    uv run --with osmium --with numpy --with pillow tools/osm_bake.py usvi.osm \
        --bbox 17.62,-65.15,18.52,-64.25 --zoom 13 --coast --no-rivers --min-peak 150 --out data/locations/usvi/osm
    (--coast also needs: --with scipy)

The input can be a .osm.pbf extract (geofabrik.de) or an .osm file from the Overpass API.
--bbox is SOUTH,WEST,NORTH,EAST in degrees. --coast builds a land/sea mask from the
OSM coastline (everything outside the coastline rings becomes SEA), for islands and
coasts. Runways found in the data are printed, to help fill in location.json.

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

ZOOM = 14  # about 6.6 m per pixel at 46.7° N (the default; see --zoom)

# Land-cover classes (the byte values in landcover.bin). Keep in sync with scripts/land_cover.gd.
NONE, MEADOW, FARMLAND, FOREST, RESIDENTIAL, INDUSTRIAL, WATER, ROCK, GLACIER, ORCHARD, FARMYARD, SCRUB, SEA, SAND = range(14)
N_CLASSES = 14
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
    ("natural", "beach"): SAND,
    ("natural", "sand"): SAND,
    ("natural", "wetland"): SCRUB,
    ("natural", "water"): WATER,
    ("waterway", "riverbank"): WATER,
    ("landuse", "reservoir"): WATER,
    ("landuse", "basin"): WATER,
}
# Later classes paint over earlier ones.
DRAW_ORDER = [MEADOW, FARMLAND, ORCHARD, SCRUB, FARMYARD, RESIDENTIAL, INDUSTRIAL, FOREST, ROCK, SAND, GLACIER, WATER]

# Line kinds (keep in sync with scripts/land_cover.gd) and their width in metres.
ROAD_KINDS = {
    "motorway": 0, "trunk": 1, "primary": 2, "secondary": 3, "tertiary": 4,
    "unclassified": 5, "residential": 5, "living_street": 5,
    "motorway_link": 7, "trunk_link": 7, "primary_link": 7, "secondary_link": 7,
}
RAIL_KIND = 6
SEA_DIST_UNIT = 20.0  # metres per step of seadist.bin
LINE_WIDTH = {0: 22.0, 1: 13.0, 2: 9.0, 3: 7.5, 4: 6.5, 5: 5.0, 6: 4.0, 7: 6.0}
RIVER_WIDTH = {"river": 18.0, "canal": 10.0}


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("pbf")
    ap.add_argument("--bbox", default="46.50,7.55,46.84,8.28")
    ap.add_argument("--out", default=os.path.join(os.path.dirname(__file__), "..", "data", "locations", "alps", "osm"))
    ap.add_argument("--zoom", type=int, default=ZOOM, help="grid zoom: 14 is ~6.6 m/px in the Alps, 13 twice that")
    ap.add_argument("--coast", action="store_true", help="build a land/sea mask from the coastline")
    ap.add_argument("--no-rivers", action="store_true", help="leave out river lines (islands with only dry ravines)")
    ap.add_argument("--min-peak", type=float, default=1800.0, help="lowest peak (m) to label on the map")
    args = ap.parse_args()
    zoom = args.zoom
    south, west, north, east = (float(v) for v in args.bbox.split(","))

    world = 256.0 * 2 ** zoom

    def merc(lon: float, lat: float) -> tuple[float, float]:
        lr = math.radians(lat)
        return ((lon + 180.0) / 360.0 * world,
                (1.0 - math.log(math.tan(lr) + 1.0 / math.cos(lr)) / math.pi) / 2.0 * world)

    gx0, gy0 = (math.floor(v) for v in merc(west, north))
    gx1, gy1 = (math.ceil(v) for v in merc(east, south))
    w, h = gx1 - gx0, gy1 - gy0
    lat_mid = math.radians((south + north) / 2)
    m_per_px = 156543.03392 * math.cos(lat_mid) / 2 ** zoom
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
    coast = []       # coastline ways: list of (node ids, points)
    runways = []     # (ref, points, width m)
    aerodromes = []  # (name, icao, x, y)

    keys = ("landuse", "natural", "waterway", "highway", "railway", "place", "aeroway")
    fp = (osmium.FileProcessor(args.pbf)
          .with_locations()
          .with_areas(osmium.filter.KeyFilter("landuse", "natural", "waterway", "aeroway"))
          .with_filter(osmium.filter.KeyFilter(*keys)))
    seen = 0
    for o in fp:
        seen += 1
        if seen % 500000 == 0:
            print(f"  {seen} objects…", file=sys.stderr)
        tags = o.tags
        if tags.get("aeroway") == "aerodrome":
            aerodromes.append((tags.get("name", "?"), tags.get("icao", "")))
            continue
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
        if o.is_way() and tags.get("natural") == "coastline":
            try:
                coast.append(([n.ref for n in o.nodes], [local(n.location) for n in o.nodes]))
            except osmium.InvalidLocationError:
                pass
            continue
        if o.is_way() and tags.get("aeroway") == "runway":
            try:
                pts = [local(n.location) for n in o.nodes]
                rw_width = float(tags.get("width", "0").split()[0] or 0)
            except (osmium.InvalidLocationError, ValueError):
                continue
            runways.append((tags.get("ref", "?"), pts, rw_width, [(n.location.lat, n.location.lon) for n in o.nodes]))
            continue
        if o.is_area():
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
            elif ww in RIVER_WIDTH and not args.no_rivers \
                    and tags.get("intermittent") != "yes" and tags.get("seasonal") != "yes":
                pass  # (dry most of the year, like the "guts" of the Virgin Islands: leave out)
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
                if ele >= args.min_peak:
                    peaks.append([name, round(x, 1), round(y, 1), round(ele)])

    print(f"{seen} objects read; areas: " + ", ".join(f"{c}={len(areas[c])}" for c in DRAW_ORDER))
    print(f"{len(lines)} roads/railways, {len(rivers)} rivers, {len(places)} places, {len(peaks)} peaks, {len(lakes)} lakes")

    grid = np.zeros((h, w), dtype=np.uint8)
    if args.coast:
        rings = join_coastline(coast)
        print(f"{len(coast)} coastline ways joined into {len(rings)} rings "
              f"({sum(1 for r in rings if r[0]) } closed)")
        land = Image.new("1", (w, h), 0)
        d = ImageDraw.Draw(land)
        for closed, pts in rings:
            if len(pts) >= 3:
                d.polygon(pts, fill=1)
        grid[~np.asarray(land, dtype=bool)] = SEA
        # Distance from the shore, for a made-up sea floor (the public elevation tiles
        # are flat at 0 m over much of the sea). Stored at 1/4 resolution in units of
        # SEA_DIST_UNIT metres, capped at 255.
        from scipy.ndimage import distance_transform_edt
        dist_px = distance_transform_edt(~np.asarray(land, dtype=bool))
        seadist = np.clip(dist_px[::4, ::4] * m_per_px / SEA_DIST_UNIT, 0, 255).astype(np.uint8)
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
    if args.coast:
        # Bays are sometimes mapped as water areas too; the sea mask wins there.
        grid[~np.asarray(land, dtype=bool)] = SEA

    roads = Image.new("1", (w, h), 0)
    d = ImageDraw.Draw(roads)
    for kind, _bridge, pts in lines:
        d.line(pts, fill=1, width=max(1, round(LINE_WIDTH[kind] / m_per_px)), joint="curve")
    grid[np.asarray(roads, dtype=bool)] |= ROAD_BIT

    os.makedirs(args.out, exist_ok=True)
    with gzip.open(os.path.join(args.out, "landcover.bin"), "wb", compresslevel=9) as f:
        f.write(grid.tobytes())
    sea_meta = None
    if args.coast:
        with gzip.open(os.path.join(args.out, "seadist.bin"), "wb", compresslevel=9) as f:
            f.write(seadist.tobytes())
        sea_meta = {"w": int(seadist.shape[1]), "h": int(seadist.shape[0]), "step": 4, "unit": SEA_DIST_UNIT}
    elif os.path.exists(os.path.join(args.out, "seadist.bin")):
        os.remove(os.path.join(args.out, "seadist.bin"))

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
        "zoom": zoom, "x0": gx0, "y0": gy0, "w": w, "h": h,
        "lines": index,
        "places": places,
        "peaks": peaks,
        "lakes": lakes,
    }
    if sea_meta:
        meta["sea_distance"] = sea_meta
    with open(os.path.join(args.out, "osm.json"), "w", encoding="utf-8") as f:
        json.dump(meta, f, ensure_ascii=False, separators=(",", ":"))

    counts = np.bincount((grid & 127).ravel(), minlength=N_CLASSES) / grid.size * 100
    print("cover %: " + ", ".join(f"{c}:{counts[c]:.1f}" for c in range(N_CLASSES)))
    for name, icao in aerodromes:
        print(f"aerodrome: {icao or '----'} {name}")
    for ref, pts, rw_width, ll in runways:
        (lat0, lon0), (lat1, lon1) = ll[0], ll[-1]
        n = (lat1 - lat0) * 111320.0
        e = (lon1 - lon0) * 111320.0 * math.cos(math.radians((lat0 + lat1) / 2))
        hdg = math.degrees(math.atan2(e, n)) % 360
        print(f"runway {ref}: centre {(lat0 + lat1) / 2:.5f},{(lon0 + lon1) / 2:.5f}  "
              f"true {hdg:.1f}°  length {math.hypot(n, e):.0f} m  width {rw_width or '?'} m")
    print(f"roads: {(grid >= ROAD_BIT).mean() * 100:.1f}% of pixels")
    for n in ("landcover.bin", "lines.bin", "osm.json", "seadist.bin"):
        if os.path.exists(os.path.join(args.out, n)):
            print(f"  {n}: {os.path.getsize(os.path.join(args.out, n)) / 1e6:.1f} MB")


def join_coastline(ways: list) -> list:
    """Joins coastline ways end to end. Returns [(closed, points)]. Rings cut by the
    edge of the extract are closed with a straight line, which is close enough when
    the extract reaches a little past the islands."""
    by_start = {}
    for ids, pts in ways:
        by_start.setdefault(ids[0], []).append((ids, pts))
    used = set()
    rings = []
    for ids, pts in ways:
        if id(pts) in used:
            continue
        used.add(id(pts))
        ring_ids = list(ids)
        ring = list(pts)
        while ring_ids[0] != ring_ids[-1]:
            nxt = None
            for cand in by_start.get(ring_ids[-1], []):
                if id(cand[1]) not in used:
                    nxt = cand
                    break
            if nxt is None:
                break
            used.add(id(nxt[1]))
            ring_ids += nxt[0][1:]
            ring += nxt[1][1:]
        rings.append((ring_ids[0] == ring_ids[-1], ring))
    # Open chains: try joining them backwards too (a chain may start mid-ring).
    return rings


if __name__ == "__main__":
    main()
