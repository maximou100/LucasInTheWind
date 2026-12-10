#!/usr/bin/env python3
"""Reference implementation of the Lucas in the Wind slope-wind maths (our own, clean-room).

This is the ORACLE for the Swift `SlopeWindMath` module. It is deliberately plain Python
(only Pillow, for PNG decoding) so every number is easy to audit.

Usage:
    python3 -I reference_slopewind.py <Handover dir>     # writes golden/golden-v1.json

Conventions (see Handover/03-slope-wind-algorithm.md):
  * Wind direction θ is meteorological: the direction the wind blows FROM, in degrees clockwise from north.
  * u = east component and v = north component of the wind's motion:  u = -s·sin θ,  v = -s·cos θ.
  * Terrain gradient ∇h = (∂h/∂east, ∂h/∂north). Downslope unit vector d = -∇h/|∇h|.
  * up    = -(u·dₑ + v·dₙ)   > 0  ⇒ wind blows UPHILL (upslope / windward)
  * cross = -u·dₙ + v·dₑ     > 0  ⇒ wind comes from your LEFT when you stand facing uphill
  * aspect = azimuth of d (the direction the slope faces), degrees clockwise from north.
"""
from __future__ import annotations

import glob
import json
import math
import os
import sys

from PIL import Image

R_EARTH = 6378137.0
TILE = 256
ZOOM = 12

# Kite-filter defaults (user-adjustable in the app; tests use these values).
KITE_MIN_SPEED = 4.0      # m/s  (~15 km/h)
KITE_MAX_SPEED = 10.0     # m/s  (~36 km/h)
KITE_MIN_SLOPE = 5.0      # degrees
KITE_MAX_SLOPE = 30.0     # degrees
KITE_MAX_OFF_UPSLOPE = 60.0  # degrees between the wind's motion and straight uphill
FLAT_SLOPE = 3.0          # degrees; below this the terrain is "flat" and up/cross are reported as 0


# ---------------------------------------------------------------- geometry
def lonlat_to_global_px(lat: float, lon: float, z: int = ZOOM) -> tuple[float, float]:
    n = TILE * (2 ** z)
    x = (lon + 180.0) / 360.0 * n
    phi = math.radians(lat)
    y = (1.0 - math.log(math.tan(phi) + 1.0 / math.cos(phi)) / math.pi) / 2.0 * n
    return x, y


def global_px_to_lat(y: float, z: int = ZOOM) -> float:
    n = TILE * (2 ** z)
    return math.degrees(math.atan(math.sinh(math.pi * (1.0 - 2.0 * y / n))))


def metres_per_px(lat: float, z: int = ZOOM) -> float:
    return math.cos(math.radians(lat)) * 2.0 * math.pi * R_EARTH / (TILE * (2 ** z))


# ---------------------------------------------------------------- terrain
class TerrainMosaic:
    """All terrarium tiles of one zoom level, addressed by global pixel."""

    def __init__(self, tiles_dir: str, z: int = ZOOM):
        self.z = z
        self.tiles: dict[tuple[int, int], list[float]] = {}
        for f in glob.glob(os.path.join(tiles_dir, str(z), "*", "*.png")):
            tx = int(os.path.basename(os.path.dirname(f)))
            ty = int(os.path.splitext(os.path.basename(f))[0])
            im = Image.open(f).convert("RGB")
            assert im.size == (TILE, TILE), f
            px = im.load()
            self.tiles[(tx, ty)] = [
                px[i % TILE, i // TILE][0] * 256 + px[i % TILE, i // TILE][1] + px[i % TILE, i // TILE][2] / 256 - 32768
                for i in range(TILE * TILE)
            ]
        if not self.tiles:
            raise SystemExit(f"no terrain tiles under {tiles_dir} (z={z}); refusing to produce empty goldens")

    def h(self, gx: int, gy: int) -> float:
        t = self.tiles[(gx // TILE, gy // TILE)]  # KeyError = sampling outside the fixture: fail loudly
        return t[(gy % TILE) * TILE + (gx % TILE)]

    def terrain_at(self, lat: float, lon: float) -> dict:
        """Elevation, gradient, slope, aspect and downslope vector at the pixel containing (lat, lon).
        Rule (must match Swift exactly): use pixel (floor(x), floor(y)); central differences with its 4 neighbours;
        metres-per-pixel evaluated at that pixel's centre latitude."""
        x, y = lonlat_to_global_px(lat, lon, self.z)
        gx, gy = math.floor(x), math.floor(y)
        mpp = metres_per_px(global_px_to_lat(gy + 0.5, self.z), self.z)
        dh_de = (self.h(gx + 1, gy) - self.h(gx - 1, gy)) / (2 * mpp)
        dh_dn = (self.h(gx, gy - 1) - self.h(gx, gy + 1)) / (2 * mpp)  # image y grows southward
        grad = math.hypot(dh_de, dh_dn)
        slope = math.degrees(math.atan(grad))
        if grad == 0:
            de = dn = 0.0
            aspect = None
        else:
            de, dn = -dh_de / grad, -dh_dn / grad
            aspect = (math.degrees(math.atan2(de, dn)) + 360.0) % 360.0
        return {"pixel": [gx, gy], "elevation_m": self.h(gx, gy), "metres_per_px": mpp,
                "slope_deg": slope, "aspect_deg": aspect, "down_e": de, "down_n": dn}


# ---------------------------------------------------------------- wind
def uv_from_speed_dir(speed: float, from_deg: float) -> tuple[float, float]:
    t = math.radians(from_deg)
    return -speed * math.sin(t), -speed * math.cos(t)


def km_between(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    """Equirectangular distance (km). Must match Swift exactly; fine at region scale (< 200 km)."""
    mid = math.radians((lat1 + lat2) / 2)
    dx = (lon2 - lon1) * math.cos(mid) * 111.320
    dy = (lat2 - lat1) * 110.574
    return math.hypot(dx, dy)


def idw_uv(cells: list[dict], hour_index: int, lat: float, lon: float, level: str = "10m") -> tuple[float, float] | None:
    """Inverse-distance weighting, k=4 nearest VALID cells, power 2, on u and v (never on speed/direction).
    Ties broken by original cell order. Returns None when no cell has data (e.g. past the model horizon)."""
    sk, dk = f"wind_speed_{level}", f"wind_direction_{level}"
    if level == "700hPa":
        sk, dk = "wind_speed_700hPa", "wind_direction_700hPa"
    cand = []
    for idx, c in enumerate(cells):
        s, d = c["hourly"][sk][hour_index], c["hourly"][dk][hour_index]
        if s is None or d is None:
            continue
        cand.append((km_between(lat, lon, c["latitude"], c["longitude"]), idx, s, d))
    if not cand:
        return None
    cand.sort(key=lambda t: (t[0], t[1]))
    near = cand[:4]
    if near[0][0] < 1e-6:
        return uv_from_speed_dir(near[0][2], near[0][3])
    wsum = usum = vsum = 0.0
    for dist, _, s, d in near:
        w = 1.0 / (dist * dist)
        u, v = uv_from_speed_dir(s, d)
        wsum += w; usum += w * u; vsum += w * v
    return usum / wsum, vsum / wsum


# ---------------------------------------------------------------- slope wind
def slope_wind(u: float, v: float, terr: dict) -> dict:
    de, dn, slope = terr["down_e"], terr["down_n"], terr["slope_deg"]
    speed = math.hypot(u, v)
    if slope < FLAT_SLOPE:
        up = cross = 0.0
        off = None
        flat = True
    else:
        up = -(u * de + v * dn)
        cross = -u * dn + v * de
        off = math.degrees(math.acos(max(-1.0, min(1.0, up / speed)))) if speed > 0 else None
        flat = False
    kite = (not flat and KITE_MIN_SPEED <= speed <= KITE_MAX_SPEED
            and KITE_MIN_SLOPE <= slope <= KITE_MAX_SLOPE
            and off is not None and off <= KITE_MAX_OFF_UPSLOPE)
    return {"u": u, "v": v, "speed": speed, "up": up, "cross": cross,
            "off_upslope_deg": off, "flat": flat, "kite_match": kite}


# ---------------------------------------------------------------- synthetic cases (no data needed)
def synthetic_cases() -> list[dict]:
    """Analytic checks of the sign conventions. A plane whose downslope vector is given directly."""
    cases = []
    def add(name, down_e, down_n, slope, speed, from_deg, expect):
        terr = {"down_e": down_e, "down_n": down_n, "slope_deg": slope}
        u, v = uv_from_speed_dir(speed, from_deg)
        out = slope_wind(u, v, terr)
        for k, val in expect.items():
            assert abs(out[k] - val) < 1e-9 if isinstance(val, float) else out[k] == val, (name, k, out[k], val)
        cases.append({"name": name, "input": {"down_e": down_e, "down_n": down_n, "slope_deg": slope,
                                              "speed": speed, "from_deg": from_deg},
                      "expected": {k: out[k] for k in ("u", "v", "up", "cross", "flat", "kite_match")}})
    # East-facing slope (downhill points east). East wind blows onto it → pure upslope.
    add("east-facing, wind from E", 1.0, 0.0, 20.0, 6.0, 90.0, {"up": 6.0, "cross": 0.0, "kite_match": True})
    # Same slope, wind from W → pure downslope.
    add("east-facing, wind from W", 1.0, 0.0, 20.0, 6.0, 270.0, {"up": -6.0, "cross": 0.0, "kite_match": False})
    # Facing uphill = facing west. Wind from N arrives from your RIGHT → cross negative.
    add("east-facing, wind from N", 1.0, 0.0, 20.0, 6.0, 0.0, {"up": 0.0, "cross": -6.0, "kite_match": False})
    add("east-facing, wind from S", 1.0, 0.0, 20.0, 6.0, 180.0, {"up": 0.0, "cross": 6.0, "kite_match": False})
    # North-facing slope, wind from N → upslope; too strong → no kite match.
    add("north-facing, strong N", 0.0, 1.0, 15.0, 14.0, 0.0, {"up": 14.0, "kite_match": False})
    # 45° off upslope still inside the 60° cone.
    add("east-facing, wind from NE", 1.0, 0.0, 15.0, 6.0, 45.0, {"kite_match": True})
    # Flat ground → up/cross forced to 0, never a kite match.
    add("flat", 1.0, 0.0, 2.0, 6.0, 90.0, {"up": 0.0, "cross": 0.0, "flat": True, "kite_match": False})
    return cases


# ---------------------------------------------------------------- agreement & windows (03 §7)
def agreement(ups: list[float | None], speeds: list[float | None]) -> str:
    """Model agreement for one hour at one point. Inputs are per-model (None = model has no data)."""
    pairs = [(u, s) for u, s in zip(ups, speeds) if u is not None and s is not None]
    if len(pairs) < 2:
        return "n/a"
    signs = {1 if u > 0 else -1 for u, _ in pairs if abs(u) >= 1.0}
    spread = max(s for _, s in pairs) - min(s for _, s in pairs)
    if len(signs) > 1 or spread > 6.0:
        return "low"
    if spread <= 3.0:
        return "high"
    return "medium"


def windows(flags: list[bool | None], min_hours: int = 2) -> list[list[int]]:
    """Kite windows: maximal runs of consecutive True of length ≥ min_hours. None (no data) breaks a run.
    Returns [start_index, end_index_inclusive] pairs."""
    out, start = [], None
    for i, f in enumerate(flags + [None]):
        if f is True:
            start = i if start is None else start
        else:
            if start is not None and i - start >= min_hours:
                out.append([start, i - 1])
            start = None
    return out


def all_agree_flags(per_model_flags: list[list[bool | None]]) -> list[bool | None]:
    """Hour is True only when ≥ 2 models have data and every model with data matches; None when < 2 have data."""
    out = []
    for hour in zip(*per_model_flags):
        have = [f for f in hour if f is not None]
        out.append(None if len(have) < 2 else all(have))
    return out


def fact_cases() -> dict:
    ag = [
        ("two models agree, light spread", [3.0, 2.5], [6.0, 5.0], "high"),
        ("one model only", [3.0, None], [6.0, None], "n/a"),
        ("no data", [None, None], [None, None], "n/a"),
        ("opposite signs", [3.0, -2.0], [6.0, 5.0], "low"),
        ("opposite signs but one is light (<1)", [3.0, -0.5], [6.0, 5.0], "high"),
        ("all light", [0.4, -0.6, 0.2], [1.0, 1.5, 0.8], "high"),
        ("spread 4.5 → medium", [3.0, 4.0], [5.0, 9.5], "medium"),
        ("spread 7 → low", [3.0, 4.0], [5.0, 12.0], "low"),
    ]
    agreement_cases = []
    for name, ups, spd, exp in ag:
        got = agreement(ups, spd)
        assert got == exp, (name, got, exp)
        agreement_cases.append({"name": name, "ups": ups, "speeds": spd, "expected": got})
    wn = [
        ("single-hour blip is not a window", [False, True, False, False], []),
        ("two hours make a window", [False, True, True, False], [[1, 2]]),
        ("gap of one hour splits", [True, True, False, True, True, True], [[0, 1], [3, 5]]),
        ("no data breaks a window", [True, True, None, True, True], [[0, 1], [3, 4]]),
        ("window at the end", [False, True, True, True], [[1, 3]]),
    ]
    window_cases = []
    for name, flags, exp in wn:
        got = windows(flags)
        assert got == exp, (name, got, exp)
        window_cases.append({"name": name, "flags": flags, "min_hours": 2, "expected": got})
    aa_in = [[True, True, None, False], [True, False, None, None], [True, True, True, None]]
    aa = all_agree_flags(aa_in)
    assert aa == [True, False, None, None], aa  # hour 4: only one model has data → n/a
    return {"agreement": agreement_cases, "windows": window_cases,
            "all_agree": [{"per_model_flags": aa_in, "expected": aa}]}


# ---------------------------------------------------------------- main
SAMPLES = [  # (name, lat, lon). Points inside the Bow Summit fixture region.
    ("Bow Lake", 51.674, -116.464),
    ("Bow Summit area", 51.708, -116.505),
    ("Crowfoot slope", 51.640, -116.420),
    ("Bow Hut approach", 51.650, -116.490),
    ("Peyto valley", 51.720, -116.530),
    ("Hector area", 51.580, -116.300),
    ("Dolomite Pass area", 51.680, -116.370),
    ("Mistaya", 51.760, -116.560),
]
MODEL_FILES = {
    "hrdps": "region-gem_hrdps_continental.json",
    "rdps": "region-gem_regional.json",
    "gdps": "region-gem_global.json",
    "ecmwf": "region-ecmwf_ifs025.json",
}
HOURS = [0, 6, 12, 24, 47]  # indices into the fixture time axis; 47 is past the HRDPS horizon → null expected


def main(handover: str) -> None:
    fx = os.path.join(handover, "Fixtures.bundle")
    mosaic = TerrainMosaic(os.path.join(fx, "terrain"))
    models = {}
    for key, fname in MODEL_FILES.items():
        cells = json.load(open(os.path.join(fx, "openmeteo", fname)))
        assert isinstance(cells, list) and cells, f"{fname}: expected a non-empty list of cells"
        models[key] = cells
    times = models["hrdps"][0]["hourly"]["time"]

    out = {"version": 1, "generated_by": "tools/reference_slopewind.py",
           "constants": {"zoom": ZOOM, "R_EARTH": R_EARTH, "kite_min_speed": KITE_MIN_SPEED,
                         "kite_max_speed": KITE_MAX_SPEED, "kite_min_slope": KITE_MIN_SLOPE,
                         "kite_max_slope": KITE_MAX_SLOPE, "kite_max_off_upslope": KITE_MAX_OFF_UPSLOPE,
                         "flat_slope": FLAT_SLOPE, "idw_k": 4, "idw_power": 2},
           "tolerances_rule": "absolute tolerances; any numeric field not listed uses 'default'",
           "tolerances": {"default": 1e-6, "elevation_m": 0.01, "metres_per_px": 1e-6, "slope_deg": 1e-6,
                          "aspect_deg": 1e-6, "down_e": 1e-6, "down_n": 1e-6, "u": 1e-6, "v": 1e-6,
                          "speed": 1e-6, "up": 1e-6, "cross": 1e-6, "off_upslope_deg": 1e-6,
                          "uv": 1e-6, "up_cross": 1e-6},
           "synthetic": synthetic_cases(), "facts": fact_cases(), "samples": [], "uniform_wind": []}
    n_values = 0
    for name, lat, lon in SAMPLES:
        terr = mosaic.terrain_at(lat, lon)
        row = {"name": name, "lat": lat, "lon": lon, "terrain": terr, "wind": []}
        for model, cells in models.items():
            for hi in HOURS:
                uv = idw_uv(cells, hi, lat, lon)
                entry = {"model": model, "hour_index": hi, "time_utc": times[hi]}
                if uv is None:
                    entry["result"] = None
                else:
                    entry["result"] = slope_wind(uv[0], uv[1], terr)
                    n_values += 1
                row["wind"].append(entry)
        out["samples"].append(row)
        # Uniform wind over real terrain: exercises the kite branch, which today's light real winds never reach.
        for from_deg in range(0, 360, 45):
            for speed in (7.0, 12.0):
                u, v = uv_from_speed_dir(speed, float(from_deg))
                out["uniform_wind"].append({"sample": name, "speed": speed, "from_deg": float(from_deg),
                                            "result": slope_wind(u, v, terr)})

    # Control checks: refuse to write goldens that could not possibly be right.
    assert n_values > 100, f"only {n_values} wind values computed"
    bow = out["samples"][0]["terrain"]["elevation_m"]
    assert 1850 < bow < 2000, f"Bow Lake elevation {bow} m is implausible (real lake ≈ 1,920 m)"
    nulls = [w for s in out["samples"] for w in s["wind"] if w["model"] == "hrdps" and w["hour_index"] == 47]
    assert all(w["result"] is None for w in nulls), "hour 47 is past the HRDPS horizon and must be null"

    # Coverage census: every boolean branch must be exercised by real-terrain cases, or the goldens test nothing there.
    kite_true = sum(1 for c in out["uniform_wind"] if c["result"]["kite_match"])
    kite_false_sloped = sum(1 for c in out["uniform_wind"] if not c["result"]["kite_match"] and not c["result"]["flat"])
    flat_true = sum(1 for c in out["uniform_wind"] if c["result"]["flat"])
    up_pos = sum(1 for c in out["uniform_wind"] if c["result"]["up"] > 0.5)
    up_neg = sum(1 for c in out["uniform_wind"] if c["result"]["up"] < -0.5)
    census = {"kite_true": kite_true, "kite_false_sloped": kite_false_sloped, "flat": flat_true,
              "up_positive": up_pos, "up_negative": up_neg,
              "real_wind_kite_true": sum(1 for s in out["samples"] for w in s["wind"]
                                         if w["result"] and w["result"]["kite_match"])}
    assert kite_true >= 10 and kite_false_sloped >= 10 and flat_true >= 1 and up_pos >= 10 and up_neg >= 10, census
    out["coverage_census"] = census

    dst = os.path.join(handover, "golden", "golden-v1.json")
    with open(dst, "w") as f:
        json.dump(out, f, indent=1, sort_keys=True)
    print(f"wrote {dst}: {len(out['synthetic'])} synthetic, {len(SAMPLES)} samples, {n_values} wind results,"
          f" {len(out['uniform_wind'])} uniform-wind cases; Bow Lake elevation {bow:.1f} m; census {census}")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
