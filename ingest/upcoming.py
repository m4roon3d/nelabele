"""Upcoming infrastructure for the map: metro and suburban rail lines being built,
the Business Corridor (PRR) and the planned townships, with their status.

Hand-curated: each project below has its status, the expected year and the
news report it comes from, checked on CHECKED. Lines already in OpenStreetMap
(Blue Line, Pink Line, PRR) are copied from app/assets/infra.geojson; the
others are drawn through their main stops and are approximate, as are the
township outlines (circles of the announced area around the villages named in
reports). Update a project's fields and re-run when news changes.

  python ingest/upcoming.py app/assets/infra.geojson app/assets/upcoming.geojson
"""
import json
import math
import sys

CHECKED = "2026-12-02"

PROJECTS = [
    {
        "id": "blue",
        "name": "Blue Line metro (Silk Board – KR Puram – Airport)",
        "kind": "metro",
        "status": "Under construction; trial runs began in November 2026",
        "expected": "2027–28",
        "note": "Hebbal–Airport targeted for about September 2027 and the whole line for about March 2028.",
        "sources": [
            "https://www.nativeplanet.com/news/bengaluru-metro-update-2026-blue-line-deadlines-pink-line-opening-orr-traffic-011-23813.html",
            "https://telanganatoday.com/bengaluru-metro-blue-line-begins-trial-runs-airport-connectivity-a-step-closer",
        ],
        "osm": [("metro", "Namma Metro - Phase 2A"), ("metro", "Namma Metro - Phase 2B"),
                ("metro_planned", "Namma Metro - Phase 2A"), ("metro_planned", "Namma Metro - Phase 2B")],
        "exact": True,
    },
    {
        "id": "pink",
        "name": "Pink Line metro, underground part (Tavarekere – Nagawara)",
        "kind": "metro",
        "status": "Under construction; the elevated part to Kalena Agrahara opened on 14 Nov 2026",
        "expected": "2027",
        "note": "The full Pink Line was targeted for March 2027.",
        "sources": [
            "https://thefederal.com/category/states/south/karnataka/bengaluru-metro-pink-line-opens-ground-report-day-1-262946",
            "https://businesstoday.in/latest/trends/photo/bengaluru-metros-pink-line-targets-august-15-launch-blue-line-airport-link-and-more-green-line-trains-all-details-548373-2026-08-10",
        ],
        "osm": [("metro", "Pink Line (Kalena Agrahara - Nagawara)")],
        "min_lat": 12.925,  # only the underground part north of Tavarekere
        "exact": True,
    },
    {
        "id": "orange",
        "name": "Orange Line metro (JP Nagar 4th Phase – Hebbal – Kempapura)",
        "kind": "metro",
        "status": "Approved in Aug 2024; land acquisition and civil tenders under way",
        "expected": "2032",
        "note": "Runs along the western Outer Ring Road. The deadline was moved to April 2032.",
        "sources": [
            "https://www.deccanherald.com/india/karnataka/bengaluru/japan-to-lend-rs-6100-crore-for-namma-metros-phase-3-project-deadline-pushed-to-april-2032-3943140",
        ],
        "stops": [
            ("JP Nagar 4th Phase", 12.9055, 77.5990), ("JP Nagar", 12.9077, 77.5732),
            ("Kadirenahalli", 12.9146, 77.5662), ("Kamakhya", 12.9262, 77.5480),
            ("Mysuru Road", 12.9464, 77.5300), ("Nagarabhavi", 12.9600, 77.5130),
            ("Sumanahalli", 12.9870, 77.5100), ("Peenya", 13.0280, 77.5400),
            ("BEL Circle", 13.0440, 77.5600), ("Hebbal", 13.0400, 77.5920),
            ("Kempapura", 13.0533, 77.6038),
        ],
    },
    {
        "id": "magadi",
        "name": "Metro on Magadi Road (Hosahalli – Kadabagere)",
        "kind": "metro",
        "status": "Approved in Aug 2024 with the Orange Line; land acquisition under way",
        "expected": "2032",
        "note": "Second line of metro Phase 3, along Magadi Road.",
        "sources": [
            "https://www.deccanherald.com/india/karnataka/bengaluru/japan-to-lend-rs-6100-crore-for-namma-metros-phase-3-project-deadline-pushed-to-april-2032-3943140",
        ],
        "stops": [
            ("Hosahalli", 12.9740, 77.5460), ("KHB Colony", 12.9780, 77.5300),
            ("Sumanahalli Cross", 12.9870, 77.5110), ("Sunkadakatte", 12.9900, 77.4990),
            ("Herohalli", 12.9912, 77.4870), ("Byadarahalli", 12.9920, 77.4700),
            ("Kadabagere", 12.9966, 77.4334),
        ],
    },
    {
        "id": "mallige",
        "name": "Suburban rail: Mallige line (Benniganahalli – Chikkabanavara)",
        "kind": "rail",
        "status": "Under construction",
        "expected": "2028",
        "note": "K-RIDE aims to open this line first, by December 2028. Runs beside the existing railway.",
        "sources": [
            "https://newsable.asianetnews.com/gallery/karnataka-news/bengaluru-suburban-rail-project-to-begin-by-december-2028-k-ride-says-project-will-transform-future-growth-in-bengaluru-5ish9bz",
        ],
        "stops": [
            ("Benniganahalli", 12.9920, 77.6640), ("Banaswadi", 13.0140, 77.6520),
            ("Nagawara", 13.0400, 77.6220), ("Hebbal", 13.0360, 77.5900),
            ("Lottegollahalli", 13.0441, 77.5652), ("Yeshwanthpur", 13.0230, 77.5510),
            ("Shettyhalli", 13.0600, 77.5180), ("Chikkabanavara", 13.0804, 77.5019),
        ],
    },
    {
        "id": "kanaka",
        "name": "Suburban rail: Kanaka line (Heelalige – Rajanukunte)",
        "kind": "rail",
        "status": "Under construction",
        "expected": "2030",
        "note": "The whole suburban rail project has a March 2030 deadline. Runs beside the existing railway.",
        "sources": [
            "https://www.oneindia.com/bengaluru/bengaluru-suburban-rail-project-4-stations-on-25-km-mallige-line-see-construction-progress-8248629.html",
        ],
        "stops": [
            ("Heelalige", 12.8176, 77.7081), ("Huskur", 12.8600, 77.7000),
            ("Carmelaram", 12.9060, 77.7020), ("Bellandur Road", 12.9370, 77.6940),
            ("Marathahalli", 12.9570, 77.7010), ("Kaggadasapura", 12.9820, 77.6785),
            ("Channasandra", 13.0200, 77.6650), ("Hennur", 13.0340, 77.6450),
            ("Thanisandra", 13.0547, 77.6339), ("Jakkur", 13.0785, 77.6069),
            ("Yelahanka", 13.1000, 77.5960), ("Rajanukunte", 13.1692, 77.5639),
        ],
    },
    {
        "id": "prr",
        "name": "Bengaluru Business Corridor (Peripheral Ring Road)",
        "kind": "road",
        "status": "Land acquisition under way; first package (Tumakuru Rd – Ballari Rd) moving to construction",
        "expected": "2029",
        "note": "73-km, eight-lane expressway across north and east Bengaluru, targeted for around 2029.",
        "sources": [
            "https://www.oneindia.com/bengaluru/bengaluru-business-corridor-nears-execution-as-two-firms-bid-for-prr-package-1-8081733.html",
        ],
        "osm": [("ring_planned", "Business Corridor (PRR)")],
        "exact": True,
    },
    {
        "id": "kwin",
        "name": "KWIN City (Knowledge, Wellbeing & Innovation city)",
        "kind": "township",
        "status": "Launched Feb 2025; KIADB acquiring land, first phase being tendered",
        "expected": "No firm date",
        "note": "About 5,800 acres between Dobbaspet and Doddaballapur along the STRR. "
                "Drawn around Kasaghatta, Doddahejjaji and Hulikunte, villages named in reports on its land.",
        "sources": [
            "https://www.deccanherald.com/india/karnataka/an-unbalanced-scale-development-and-land-loss-3230224",
            "https://investkarnataka.co.in/wp-content/uploads/2025/02/1.pdf",
        ],
        "area": (13.266, 77.391, 5800),
    },
    {
        "id": "bidadi",
        "name": "Greater Bengaluru Integrated Township (Bidadi)",
        "kind": "township",
        "status": "Final land notification June 2026; master plan being prepared",
        "expected": "No firm date",
        "note": "About 7,500–9,600 acres in nine villages of Bidadi hobli, including Kanchugaranahalli and "
                "Byramangala. Farmers are opposing the acquisition.",
        "sources": [
            "https://citizenmatters.in/bidadi-gbit-project-land-acquisition-process-and-compensation-raises-critical-questions/",
            "https://www.thenewsminute.com/karnataka/bidadi-township-what-the-project-is-who-opposes-it-and-why",
        ],
        "area": (12.736, 77.433, 9000),
    },
]


def circle(lat, lon, acres, n=40):
    r_km = math.sqrt(acres * 0.00404686 / math.pi)
    pts = []
    for i in range(n + 1):
        a = 2 * math.pi * i / n
        pts.append([round(lon + r_km * math.cos(a) / (111.32 * math.cos(math.radians(lat))), 5),
                    round(lat + r_km * math.sin(a) / 110.57, 5)])
    return [pts]


def main(infra_path, dst):
    infra = json.load(open(infra_path))["features"]
    features, projects = [], []
    for p in PROJECTS:
        base = {"project": p["id"], "kind": p["kind"]}
        if "osm" in p:
            for f in infra:
                key = (f["properties"]["kind"], f["properties"].get("name"))
                if key not in p["osm"]:
                    continue
                g = f["geometry"]
                parts = g["coordinates"] if g["type"] == "MultiLineString" else [g["coordinates"]]
                if "min_lat" in p:
                    parts = [[c for c in part if c[1] >= p["min_lat"]] for part in parts]
                parts = [part for part in parts if len(part) >= 2]
                if parts:
                    features.append({"type": "Feature", "properties": {**base, "shape": "line"},
                                     "geometry": {"type": "MultiLineString", "coordinates": parts}})
        if "stops" in p:
            line = [[lon, lat] for _, lat, lon in p["stops"]]
            features.append({"type": "Feature", "properties": {**base, "shape": "line"},
                             "geometry": {"type": "LineString", "coordinates": line}})
            for name, lat, lon in p["stops"]:
                features.append({"type": "Feature", "properties": {**base, "shape": "stop", "name": name},
                                 "geometry": {"type": "Point", "coordinates": [lon, lat]}})
        if "area" in p:
            lat, lon, acres = p["area"]
            features.append({"type": "Feature", "properties": {**base, "shape": "area"},
                             "geometry": {"type": "Polygon", "coordinates": circle(lat, lon, acres)}})
            features.append({"type": "Feature", "properties": {**base, "shape": "label", "name": p["name"].split(" (")[0]},
                             "geometry": {"type": "Point", "coordinates": [lon, lat]}})
        projects.append({k: p[k] for k in ("id", "name", "kind", "status", "expected", "note", "sources")}
                        | {"approximate": not p.get("exact", False), "checked": CHECKED})
    out = {"type": "FeatureCollection",
           "attribution": "Lines from OpenStreetMap (ODbL) where marked exact; others approximate",
           "projects": projects, "features": features}
    json.dump(out, open(dst, "w", encoding="utf-8"), separators=(",", ":"), ensure_ascii=False)
    print(f"{dst}: {len(projects)} projects, {len(features)} features")


if __name__ == "__main__":
    main(*sys.argv[1:3])
