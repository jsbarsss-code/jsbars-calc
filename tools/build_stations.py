"""수도권 전철 역·노선 표(stations.json) 만들기 — 노선이 바뀔 때만 손으로 다시 돌린다(주간 빌드 대상 아님).

출처: OpenStreetMap 노선 관계(route=subway/light_rail/train 중 수도권 전철) — © OpenStreetMap contributors, ODbL.
출력: stations.json (저장소 루트, 배포 때 site/로 복사)
  s: [[역 이름, 경도, 위도], ...]
  l: [노선 이름, ...]
  e: [[역 a, 역 b, 분(소수 1자리), 노선 번호], ...]   # 한 방향만 적고 화면에서 양방향으로 쓴다. 급행 노선은 건너뛰는 간선이 따로 생긴다.

출근 시간은 실제 시간표가 아니라 역 사이 직선거리로 어림한다(정차 1.2분 + km당 1.3분, GTX 0.5분, 신분당선 0.8분).
화면에는 반드시 "약"을 붙이고, 환승은 화면에서 1회당 6분(걷기·기다림), 출발역 기다림 3분을 더한다.

사용:
  python tools/build_stations.py                 # Overpass에서 받아서 만든다
  python tools/build_stations.py --from DIR      # DIR/raw.json(노선 관계) + DIR/nodes.json(정차역 노드)로 만든다
"""
import json
import math
import os
import re
import sys
import urllib.parse
import urllib.request
from datetime import date

BBOX = "36.9,126.3,38.05,127.75"
OVERPASS = "https://overpass-api.de/api/interpreter"
Q_REL = f'[out:json][timeout:170];relation["route"~"^(subway|light_rail|train)$"]({BBOX});out body;'
Q_NODE = (f'[out:json][timeout:170];relation["route"~"^(subway|light_rail|train)$"]({BBOX})->.r;'
          '(node(r.r:"stop");node(r.r:"stop_entry_only");node(r.r:"stop_exit_only"););out body qt;')
STOP_ROLES = {"stop", "stop_entry_only", "stop_exit_only"}
SAME_NAME_M = 3000   # 이름이 같아도 이보다 멀면 다른 역(예: 5호선 양평 / 경의중앙선 양평)


def fetch(q):
    req = urllib.request.Request(OVERPASS, data=urllib.parse.urlencode({"data": q}).encode(), headers={"User-Agent": "jsbars-calc-stations/1.0"})
    with urllib.request.urlopen(req, timeout=200) as r:
        return json.load(r)


def dist_m(a, b):
    r = math.pi / 180
    h = math.sin((b[1] - a[1]) * r / 2) ** 2 + math.cos(a[1] * r) * math.cos(b[1] * r) * math.sin((b[0] - a[0]) * r / 2) ** 2
    return 2 * 6371000 * math.asin(math.sqrt(h))


def keep(t):
    """수도권 전철·경전철만. KTX·ITX·무궁화·공항철도 직통·북한 노선은 뺀다."""
    route, net, name = t.get("route", ""), t.get("network", ""), t.get("name", "")
    if "셔틀" in name:
        return False
    if "수도권 전철" in net:
        return True
    if route in ("subway", "light_rail") and re.search(r"서울|인천|경전철|도시철도|에버라인|신설|신림|김포|의정부|용인", name + net):
        return True
    return False


def line_of(t):
    name = t.get("name", "")
    head = name.split(":")[0].strip()
    head = re.sub(r"\s*(급행|특급|직통|일반열차|셔틀)$", "", head)
    head = re.sub(r"^(서울|수도권) (지하철|전철) ", "", head)
    head = re.sub(r"\s*(경인|경원|경부|장항|용산|병점|광명|서동탄|신창|천안|인천|경인·경부) ?(선|직통|급행|특급|구간|방면)?$", "", head)
    m = re.match(r"^([1-9])호선", head)   # 1호선 경인·경원 계통, 2호선 성수·신정지선 → 같은 노선(갈아타기 아님)
    if m and "도시철도" not in head:
        return m.group(0)
    return head or t.get("ref", "?")


def minutes(line, d_m):
    k = 0.5 if "GTX" in line or "광역급행" in line else 0.8 if "신분당" in line else 1.3
    return round(1.2 + d_m / 1000 * k, 1)


def clean(name):
    name = re.sub(r"\(.*?\)", "", name or "").strip()
    return re.sub(r"역$", "", name).strip()


def build(rels, nodes):
    node = {n["id"]: n for n in nodes if n.get("type") == "node"}
    stations = []          # [이름, x, y]
    by_name = {}           # 이름 → [역 번호]

    def station_id(n):
        nm = clean(n.get("tags", {}).get("name:ko") or n.get("tags", {}).get("name", ""))
        if not nm:
            return None
        p = (n["lon"], n["lat"])
        for i in by_name.get(nm, []):
            if dist_m(p, stations[i][1:]) <= SAME_NAME_M:
                return i
        stations.append([nm, round(p[0], 5), round(p[1], 5)])
        by_name.setdefault(nm, []).append(len(stations) - 1)
        return len(stations) - 1

    lines, edges = [], {}
    for r in rels:
        if r.get("type") != "relation":
            continue
        t = r.get("tags", {})
        if not keep(t):
            continue
        seq = []
        for m in r.get("members", []):
            if m["type"] == "node" and m["role"] in STOP_ROLES and m["ref"] in node:
                sid = station_id(node[m["ref"]])
                if sid is not None and (not seq or seq[-1] != sid):
                    seq.append(sid)
        if len(seq) < 2:
            continue
        ln = line_of(t)
        if ln not in lines:
            lines.append(ln)
        li = lines.index(ln)
        for a, b in zip(seq, seq[1:]):
            key = (min(a, b), max(a, b), li)
            d = dist_m(stations[a][1:], stations[b][1:])
            if d > 15000:      # 노선 관계의 순서가 깨진 곳(15km 넘는 한 구간)은 버린다
                continue
            mins = minutes(ln, d)
            if key not in edges or edges[key] > mins:
                edges[key] = mins
    return {
        "v": 1,
        "built": date.today().isoformat(),
        "src": "© OpenStreetMap contributors (ODbL)",
        "note": "역 사이 직선거리로 어림한 분. 실제 시간표 아님.",
        "s": stations,
        "l": lines,
        "e": [[a, b, m, li] for (a, b, li), m in sorted(edges.items())],
    }


def main():
    args = sys.argv[1:]
    if args[:1] == ["--from"]:
        d = args[1]
        rels = json.load(open(os.path.join(d, "raw.json"), encoding="utf-8"))["elements"]
        nodes = json.load(open(os.path.join(d, "nodes.json"), encoding="utf-8"))["elements"]
    else:
        rels = fetch(Q_REL)["elements"]
        nodes = fetch(Q_NODE)["elements"]
    out = build(rels, nodes)
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "stations.json")
    with open(path, "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False, separators=(",", ":"))
    print(f"역 {len(out['s'])}곳 · 노선 {len(out['l'])}개 · 간선 {len(out['e'])}개 → {os.path.normpath(path)}")
    print("노선:", ", ".join(out["l"]))


if __name__ == "__main__":
    main()
