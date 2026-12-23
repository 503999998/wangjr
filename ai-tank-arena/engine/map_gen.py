"""全连通随机迷宫生成器、拆墙造环、安全出生点校验与 map.json 导出。"""

from __future__ import annotations

import json
import math
import random
import time
from collections import deque
from pathlib import Path
from typing import Any

# 默认物理与对局常量（均可在生成地图时按配置覆盖）
DEFAULT_CELL_SIZE: float = 80.0
DEFAULT_TANK_RADIUS: float = 11.5  # 直径 23，单元格宽 80 = 3.48 倍直径，走位与躲弹更灵活
DEFAULT_TANK_SPEED: float = 135.0
DEFAULT_TANK_TURN_SPEED: float = 4.8  # rad/s（高敏捷转向，移速不变）
DEFAULT_BULLET_SPEED: float = 320.0
DEFAULT_BULLET_RADIUS: float = 3.5
DEFAULT_MAX_BOUNCES: int = 7
DEFAULT_MAX_ACTIVE_BULLETS: int = 5
DEFAULT_BULLET_LIFE: float = 8.0
DEFAULT_FIRE_COOLDOWN: float = 0.28
DEFAULT_MATCH_DURATION: float = 150.0
DEFAULT_TICK_RATE: int = 60
DEFAULT_ZONE_START_TIME: float = 60.0
DEFAULT_ZONE_SHRINK_SPEED: float = 5.5  # px/s


def _segment_intersection_t(
    ax: float, ay: float, bx: float, by: float,
    cx: float, cy: float, dx: float, dy: float,
    eps: float = 1e-9,
) -> tuple[float, float] | None:
    """计算线段 AB 与线段 CD 的参数交点 (t, u)，若无交点返回 None。"""
    rx, ry = bx - ax, by - ay
    sx, sy = dx - cx, dy - cy
    denom = rx * sy - ry * sx
    if abs(denom) < eps:
        return None
    qpx, qpy = cx - ax, cy - ay
    t = (qpx * sy - qpy * sx) / denom
    u = (qpx * ry - qpy * rx) / denom
    if -eps <= t <= 1.0 + eps and -eps <= u <= 1.0 + eps:
        return t, u
    return None


def _has_line_of_sight(
    p1: tuple[float, float],
    p2: tuple[float, float],
    walls: list[list[float]],
    ignore_wall_idx: int = -1,
    t_min: float = 1e-5,
    t_max: float = 1.0 - 1e-5,
) -> bool:
    """判断点 p1 到点 p2 之间是否无任何墙体阻挡。"""
    x1, y1 = p1
    x2, y2 = p2
    for idx, w in enumerate(walls):
        if idx == ignore_wall_idx:
            continue
        hit = _segment_intersection_t(x1, y1, x2, y2, w[0], w[1], w[2], w[3])
        if hit is not None:
            t, _ = hit
            if t_min <= t <= t_max:
                return False
    return True


def _reflect_point_across_segment(
    px: float, py: float, x1: float, y1: float, x2: float, y2: float
) -> tuple[float, float] | None:
    """将点 P 关于线段 (x1,y1)-(x2,y2) 所在直线镜像反射。"""
    vx, vy = x2 - x1, y2 - y1
    seg_len_sq = vx * vx + vy * vy
    if seg_len_sq < 1e-9:
        return None
    # 投影点
    proj = ((px - x1) * vx + (py - y1) * vy) / seg_len_sq
    foot_x = x1 + proj * vx
    foot_y = y1 + proj * vy
    return (2.0 * foot_x - px, 2.0 * foot_y - py)


def can_hit_within_one_bounce(
    p1: tuple[float, float],
    p2: tuple[float, float],
    walls: list[list[float]],
    tank_radius: float = DEFAULT_TANK_RADIUS,
) -> bool:
    """严格判定两点之间是否存在「直瞄」或「至多 1 次墙面反弹」的可命中弹道。"""
    # 1. 直线直瞄检查（含轻微半径偏移防擦边）
    if _has_line_of_sight(p1, p2, walls):
        return True

    # 2. 单次反弹精确镜像法：将 p2 关于每面墙镜像反射，校验两段射线均无遮挡
    x1, y1 = p1
    for idx, w in enumerate(walls):
        ref = _reflect_point_across_segment(p2[0], p2[1], w[0], w[1], w[2], w[3])
        if ref is None:
            continue
        hit = _segment_intersection_t(x1, y1, ref[0], ref[1], w[0], w[1], w[2], w[3])
        if hit is None:
            continue
        t, u = hit
        if not (1e-4 <= t <= 1.0 - 1e-4 and 1e-4 <= u <= 1.0 - 1e-4):
            continue
        bx = x1 + t * (ref[0] - x1)
        by = y1 + t * (ref[1] - y1)
        bounce_pt = (bx, by)
        # 检查从 p1 到反弹点、再从反弹点到 p2 均不被其他墙阻挡
        if _has_line_of_sight(p1, bounce_pt, walls, ignore_wall_idx=idx) and _has_line_of_sight(
            bounce_pt, p2, walls, ignore_wall_idx=idx
        ):
            return True

    # 3. 额外对目标半径 4 个偏移点做直线检查，避免擦角直瞄
    if tank_radius > 0.0:
        offsets = [
            (tank_radius * 0.7, 0.0),
            (-tank_radius * 0.7, 0.0),
            (0.0, tank_radius * 0.7),
            (0.0, -tank_radius * 0.7),
        ]
        for ox, oy in offsets:
            if _has_line_of_sight(p1, (p2[0] + ox, p2[1] + oy), walls):
                return True

    return False


def _merge_wall_segments(
    h_walls: list[list[bool]],
    v_walls: list[list[bool]],
    cols: int,
    rows: int,
    cell_size: float,
) -> list[list[float]]:
    """将网格水平/垂直墙体合并为最简线段列表 [[x1, y1, x2, y2], ...]。"""
    walls: list[list[float]] = []

    # 合并水平墙（共 rows + 1 条水平线，每条线有 cols 段）
    for r in range(rows + 1):
        y = round(r * cell_size, 3)
        c = 0
        while c < cols:
            if h_walls[r][c]:
                start_c = c
                while c < cols and h_walls[r][c]:
                    c += 1
                walls.append([round(start_c * cell_size, 3), y, round(c * cell_size, 3), y])
            else:
                c += 1

    # 合并垂直墙（共 cols + 1 条垂直线，每条线有 rows 段）
    for c in range(cols + 1):
        x = round(c * cell_size, 3)
        r = 0
        while r < rows:
            if v_walls[r][c]:
                start_r = r
                while r < rows and v_walls[r][c]:
                    r += 1
                walls.append([x, round(start_r * cell_size, 3), x, round(r * cell_size, 3)])
            else:
                r += 1

    return walls


def _build_adjacency(
    h_walls: list[list[bool]],
    v_walls: list[list[bool]],
    cols: int,
    rows: int,
) -> dict[tuple[int, int], list[tuple[int, int]]]:
    """构建无墙阻挡的格子邻接表，用于 BFS 连通性与最短路距离计算。"""
    adj: dict[tuple[int, int], list[tuple[int, int]]] = {}
    for r in range(rows):
        for c in range(cols):
            nbs: list[tuple[int, int]] = []
            if r > 0 and not h_walls[r][c]:
                nbs.append((c, r - 1))
            if r + 1 < rows and not h_walls[r + 1][c]:
                nbs.append((c, r + 1))
            if c > 0 and not v_walls[r][c]:
                nbs.append((c - 1, r))
            if c + 1 < cols and not v_walls[r][c + 1]:
                nbs.append((c + 1, r))
            adj[(c, r)] = nbs
    return adj


def verify_map_connectivity(
    adj: dict[tuple[int, int], list[tuple[int, int]]], cols: int, rows: int
) -> bool:
    """BFS 验证地图 100% 全连通。"""
    visited: set[tuple[int, int]] = {(0, 0)}
    q: deque[tuple[int, int]] = deque([(0, 0)])
    while q:
        cur = q.popleft()
        for nb in adj[cur]:
            if nb not in visited:
                visited.add(nb)
                q.append(nb)
    return len(visited) == cols * rows


def _bfs_distances(
    start: tuple[int, int], adj: dict[tuple[int, int], list[tuple[int, int]]]
) -> dict[tuple[int, int], int]:
    """计算从起点格到全图各格的最短路步数。"""
    dist: dict[tuple[int, int], int] = {start: 0}
    q: deque[tuple[int, int]] = deque([start])
    while q:
        cur = q.popleft()
        d = dist[cur]
        for nb in adj[cur]:
            if nb not in dist:
                dist[nb] = d + 1
                q.append(nb)
    return dist


def _cell_center(c: int, r: int, cell_size: float) -> tuple[float, float]:
    return (round((c + 0.5) * cell_size, 3), round((r + 0.5) * cell_size, 3))


def _choose_safe_angle(
    cell: tuple[int, int],
    adj: dict[tuple[int, int], list[tuple[int, int]]],
    rng: random.Random,
) -> float:
    """优先朝向某个无墙连通邻格，避免开局车头顶墙。"""
    nbs = adj.get(cell, [])
    if not nbs:
        return round(rng.uniform(0.0, math.tau), 4)
    target = rng.choice(nbs)
    dx = target[0] - cell[0]
    dy = target[1] - cell[1]
    base_ang = math.atan2(dy, dx)
    # 轻微随机偏角避免死板正交，但仍面向开阔通道
    return round(base_ang + rng.uniform(-0.22, 0.22), 4)


def _select_safe_spawns(
    num_tanks: int,
    cols: int,
    rows: int,
    cell_size: float,
    walls: list[list[float]],
    adj: dict[tuple[int, int], list[tuple[int, int]]],
    tank_radius: float,
    rng: random.Random,
    min_path_dist: int | None = None,
) -> list[dict[str, Any]] | None:
    """在全图合法格中挑选满足最短路距离且无直瞄/1次反弹互杀的安全出生点集合。"""
    all_cells = [(c, r) for r in range(rows) for c in range(cols)]
    all_dists: dict[tuple[int, int], dict[tuple[int, int], int]] = {
        cell: _bfs_distances(cell, adj) for cell in all_cells
    }
    centers: dict[tuple[int, int], tuple[float, float]] = {
        cell: _cell_center(cell[0], cell[1], cell_size) for cell in all_cells
    }

    target_dist = min_path_dist if min_path_dist is not None else max(3, (cols + rows) // 4)
    # 尝试若干次随机回溯挑选，若高人数拥挤则逐步放宽最短路步数（但绝不放宽无 1 次反弹互杀约束）
    for dist_req in range(target_dist, 1, -1):
        for _attempt in range(120):
            chosen: list[tuple[int, int]] = []
            pool = list(all_cells)
            rng.shuffle(pool)
            for cand in pool:
                if len(chosen) >= num_tanks:
                    break
                ok = True
                for prev in chosen:
                    if all_dists[cand][prev] < dist_req:
                        ok = False
                        break
                    if can_hit_within_one_bounce(
                        centers[cand], centers[prev], walls, tank_radius=tank_radius
                    ):
                        ok = False
                        break
                if ok:
                    chosen.append(cand)
            if len(chosen) == num_tanks:
                spawns: list[dict[str, Any]] = []
                for idx, cell in enumerate(chosen):
                    cx, cy = centers[cell]
                    spawns.append({
                        "slot_index": idx,
                        "cell": [cell[0], cell[1]],
                        "x": cx,
                        "y": cy,
                        "angle": _choose_safe_angle(cell, adj, rng),
                    })
                return spawns
    return None


def generate_map(
    cols: int = 10,
    rows: int = 8,
    num_tanks: int = 4,
    cell_size: float = DEFAULT_CELL_SIZE,
    loop_ratio: float = 0.25,
    seed: int | None = None,
    zone_enabled: bool = True,
    zone_start_time: float = DEFAULT_ZONE_START_TIME,
    zone_shrink_speed: float = DEFAULT_ZONE_SHRINK_SPEED,
    match_duration: float = DEFAULT_MATCH_DURATION,
    tick_rate: int = DEFAULT_TICK_RATE,
    tank_radius: float = DEFAULT_TANK_RADIUS,
) -> dict[str, Any]:
    """生成全连通随机迷宫 + 造环 + 安全出生点，返回完整 map.json 字典。"""
    if num_tanks < 2 or num_tanks > 8:
        raise ValueError("num_tanks 必须在 2 到 8 之间")
    if cell_size < tank_radius * 2.0 * 2.5:
        raise ValueError("单元格宽度必须 >= 坦克直径的 2.5 倍")

    base_seed = seed if seed is not None else random.SystemRandom().randint(1, 2**31 - 1)
    loop_ratio = max(0.15, min(0.35, loop_ratio))

    # 若某种随机拆墙造成极少数情况下找不到安全出生点（如 8 人极小图），自动微调子种子重试
    for retry in range(25):
        rng = random.Random(base_seed + retry * 7919)

        # 初始化所有墙为闭合状态
        h_walls: list[list[bool]] = [[True for _ in range(cols)] for _ in range(rows + 1)]
        v_walls: list[list[bool]] = [[True for _ in range(cols + 1)] for _ in range(rows)]

        # 1. 迭代式随机 DFS 回溯生成树（100% 保证全图连通）
        visited = [[False for _ in range(cols)] for _ in range(rows)]
        start_c, start_r = rng.randrange(cols), rng.randrange(rows)
        visited[start_r][start_c] = True
        stack: list[tuple[int, int]] = [(start_c, start_r)]

        while stack:
            cx, cy = stack[-1]
            unvisited: list[tuple[int, int, str]] = []
            if cy > 0 and not visited[cy - 1][cx]:
                unvisited.append((cx, cy - 1, "N"))
            if cy + 1 < rows and not visited[cy + 1][cx]:
                unvisited.append((cx, cy + 1, "S"))
            if cx > 0 and not visited[cy][cx - 1]:
                unvisited.append((cx - 1, cy, "W"))
            if cx + 1 < cols and not visited[cy][cx + 1]:
                unvisited.append((cx + 1, cy, "E"))

            if unvisited:
                nx, ny, direction = rng.choice(unvisited)
                if direction == "N":
                    h_walls[cy][cx] = False
                elif direction == "S":
                    h_walls[cy + 1][cx] = False
                elif direction == "W":
                    v_walls[cy][cx] = False
                elif direction == "E":
                    v_walls[cy][cx + 1] = False
                visited[ny][nx] = True
                stack.append((nx, ny))
            else:
                stack.pop()

        # 2. 随机拆除 15%–35% 剩余内墙造环，提升绕后与反弹博弈空间
        interior_walls: list[tuple[str, int, int]] = []
        for r in range(1, rows):
            for c in range(cols):
                if h_walls[r][c]:
                    interior_walls.append(("H", r, c))
        for r in range(rows):
            for c in range(1, cols):
                if v_walls[r][c]:
                    interior_walls.append(("V", r, c))

        rng.shuffle(interior_walls)
        # 8 人同图时适当保留略多墙体以确保满足无 1 次反弹直瞄约束
        eff_ratio = loop_ratio if retry == 0 else max(0.15, loop_ratio - retry * 0.02)
        remove_count = int(round(len(interior_walls) * eff_ratio))
        for kind, r, c in interior_walls[:remove_count]:
            if kind == "H":
                h_walls[r][c] = False
            else:
                v_walls[r][c] = False

        adj = _build_adjacency(h_walls, v_walls, cols, rows)
        if not verify_map_connectivity(adj, cols, rows):
            continue

        walls = _merge_wall_segments(h_walls, v_walls, cols, rows, cell_size)
        spawns = _select_safe_spawns(
            num_tanks=num_tanks,
            cols=cols,
            rows=rows,
            cell_size=cell_size,
            walls=walls,
            adj=adj,
            tank_radius=tank_radius,
            rng=rng,
        )
        if spawns is None:
            continue

        # 3. 在地图中部合法可达格中选定缩圈中心（提前在开局 map.json 暴露）
        mid_c_candidates = [max(1, min(cols - 2, cols // 2 + d)) for d in (-1, 0, 1)]
        mid_r_candidates = [max(1, min(rows - 2, rows // 2 + d)) for d in (-1, 0, 1)]
        zc = rng.choice(mid_c_candidates)
        zr = rng.choice(mid_r_candidates)
        zone_cx, zone_cy = _cell_center(zc, zr, cell_size)

        width = round(cols * cell_size, 3)
        height = round(rows * cell_size, 3)
        # 初始安全圈半径覆盖整个地图四角
        init_radius = round(
            max(
                math.hypot(zone_cx, zone_cy),
                math.hypot(width - zone_cx, zone_cy),
                math.hypot(zone_cx, height - zone_cy),
                math.hypot(width - zone_cx, height - zone_cy),
            )
            + 12.0,
            2,
        )

        map_id = f"map_{int(time.time())}_{base_seed % 100000}"
        return {
            "map_id": map_id,
            "seed": base_seed,
            "cols": cols,
            "rows": rows,
            "cell_size": cell_size,
            "width": width,
            "height": height,
            "loop_ratio": round(eff_ratio, 3),
            "walls": walls,
            "spawns": spawns,
            "zone": {
                "enabled": zone_enabled,
                "center": [zone_cx, zone_cy],
                "initial_radius": init_radius,
                "min_radius": round(tank_radius * 2.2, 2),
                "start_time": zone_start_time,
                "shrink_speed": zone_shrink_speed,
            },
            "rules": {
                "tank_radius": tank_radius,
                "tank_speed": DEFAULT_TANK_SPEED,
                "tank_turn_speed": DEFAULT_TANK_TURN_SPEED,
                "bullet_speed": DEFAULT_BULLET_SPEED,
                "bullet_radius": DEFAULT_BULLET_RADIUS,
                "max_bounces": DEFAULT_MAX_BOUNCES,
                "max_active_bullets": DEFAULT_MAX_ACTIVE_BULLETS,
                "bullet_life": DEFAULT_BULLET_LIFE,
                "fire_cooldown": DEFAULT_FIRE_COOLDOWN,
                "match_duration": match_duration,
                "tick_rate": tick_rate,
            },
        }

    raise RuntimeError(f"未能在 {cols}x{rows} 地图上为 {num_tanks} 辆坦克找到满足安全约束的出生点")


def save_map(map_data: dict[str, Any], out_dir: str | Path) -> Path:
    """将 map.json 持久化到本地目录。"""
    out_path = Path(out_dir)
    out_path.mkdir(parents=True, exist_ok=True)
    file_path = out_path / f"{map_data['map_id']}.json"
    file_path.write_text(json.dumps(map_data, ensure_ascii=False, indent=2), encoding="utf-8")
    return file_path
