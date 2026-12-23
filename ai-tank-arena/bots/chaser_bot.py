"""内置追踪靶机：基于墙体避障追踪最近敌人，直瞄开火并在缩圈时向中心转移。"""

import math
from collections import deque

_GRID_CACHE = {}


def _seg_hit(ax, ay, bx, by, cx, cy, dx, dy):
    rx, ry = bx - ax, by - ay
    sx, sy = dx - cx, dy - cy
    denom = rx * sy - ry * sx
    if abs(denom) < 1e-9:
        return False
    qpx, qpy = cx - ax, cy - ay
    t = (qpx * sy - qpy * sx) / denom
    u = (qpx * ry - qpy * rx) / denom
    return 1e-4 < t < 1.0 - 1e-4 and -1e-4 <= u <= 1.0 + 1e-4


def _clear_los(p1, p2, walls):
    x1, y1 = p1
    x2, y2 = p2
    for w in walls:
        if _seg_hit(x1, y1, x2, y2, w[0], w[1], w[2], w[3]):
            return False
    return True


def _get_nav_graph(state):
    mp = state["map"]
    key = (mp["width"], mp["height"], len(mp["walls"]))
    if key in _GRID_CACHE:
        return _GRID_CACHE[key]

    cell = 80.0
    cols = max(1, int(round(mp["width"] / cell)))
    rows = max(1, int(round(mp["height"] / cell)))
    walls = mp["walls"]
    adj = {}
    for r in range(rows):
        for c in range(cols):
            cx, cy = (c + 0.5) * cell, (r + 0.5) * cell
            nbs = []
            for dc, dr in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                nc, nr = c + dc, r + dr
                if 0 <= nc < cols and 0 <= nr < rows:
                    nx, ny = (nc + 0.5) * cell, (nr + 0.5) * cell
                    if _clear_los((cx, cy), (nx, ny), walls):
                        nbs.append((nc, nr))
            adj[(c, r)] = nbs
    _GRID_CACHE[key] = (cell, cols, rows, adj)
    return _GRID_CACHE[key]


def _next_waypoint(start_cell, goal_cell, adj):
    if start_cell == goal_cell:
        return goal_cell
    q = deque([start_cell])
    parent = {start_cell: None}
    while q:
        cur = q.popleft()
        if cur == goal_cell:
            break
        for nb in adj.get(cur, ()):
            if nb not in parent:
                parent[nb] = cur
                q.append(nb)
    if goal_cell not in parent:
        return goal_cell
    node = goal_cell
    while parent[node] is not None and parent[node] != start_cell:
        node = parent[node]
    return node


def decide(state: dict) -> dict:
    me = state["self"]
    if not me["alive"]:
        return {"move": 0, "turn": 0, "fire": False}

    walls = state["map"]["walls"]
    zone = state["zone"]
    enemies = [e for e in state["enemies"] if e["alive"]]
    if not enemies:
        return {"move": 0, "turn": 0, "fire": False}

    # 1. 若接近缩圈边缘，优先回安全圈中心
    zx, zy = zone["center"]
    in_zone_danger = (
        state["phase"] == "shrinking"
        and math.hypot(me["x"] - zx, me["y"] - zy) > zone["current_radius"] * 0.78
    )

    target = min(enemies, key=lambda e: math.hypot(e["x"] - me["x"], e["y"] - me["y"]))
    has_los = _clear_los((me["x"], me["y"]), (target["x"], target["y"]), walls)

    # 2. 若与敌人直瞄无墙且不在危险区，直接锁敌开火
    if has_los and not in_zone_danger:
        desired = math.atan2(target["y"] - me["y"], target["x"] - me["x"])
        diff = (desired - me["angle"] + math.pi) % math.tau - math.pi
        turn = 1 if diff > 0.08 else (-1 if diff < -0.08 else 0)
        dist = math.hypot(target["x"] - me["x"], target["y"] - me["y"])
        fire = abs(diff) < 0.16 and me["cooldown"] <= 0.0 and me["active_bullets"] < 4 and dist > 26.0
        move = 1 if dist > 140.0 and abs(diff) < 0.5 else (-1 if dist < 65.0 else 0)
        return {"move": move, "turn": turn, "fire": fire}

    # 3. 否则通过网格 BFS 绕过迷宫墙体追踪目标或前往安全圈中心
    cell, cols, rows, adj = _get_nav_graph(state)
    mc = max(0, min(cols - 1, int(me["x"] // cell)))
    mr = max(0, min(rows - 1, int(me["y"] // cell)))
    gx = zx if in_zone_danger else target["x"]
    gy = zy if in_zone_danger else target["y"]
    gc = max(0, min(cols - 1, int(gx // cell)))
    gr = max(0, min(rows - 1, int(gy // cell)))

    wc, wr = _next_waypoint((mc, mr), (gc, gr), adj)
    wx, wy = (wc + 0.5) * cell, (wr + 0.5) * cell
    desired = math.atan2(wy - me["y"], wx - me["x"])
    diff = (desired - me["angle"] + math.pi) % math.tau - math.pi
    turn = 1 if diff > 0.12 else (-1 if diff < -0.12 else 0)
    move = 1 if abs(diff) < 0.75 else 0
    return {"move": move, "turn": turn, "fire": False}
