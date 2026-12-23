"""坦克运动、连续线段碰撞反弹、缩圈与胜负结算物理引擎。"""

from __future__ import annotations

import math
from dataclasses import dataclass, field
from typing import Any


@dataclass
class TankState:
    id: str
    display_name: str
    x: float
    y: float
    angle: float
    color: str = "#38bdf8"
    source_mode: str = "manual"
    status_badge: str = "[手动导入]"
    alive: bool = True
    cooldown: float = 0.0
    kills: int = 0
    suicides: int = 0
    survival_time: float = 0.0
    last_score_tick: int = 0
    timeout_count: int = 0
    error_count: int = 0
    is_dnf: bool = False
    is_idle_penalty: bool = False


@dataclass
class BulletState:
    id: int
    owner_id: str
    x: float
    y: float
    vx: float
    vy: float
    bounces_left: int
    life_left: float
    bounces_used: int = 0
    age: float = 0.0
    trail: list[list[float]] = field(default_factory=list)


def _clamp_action(raw: Any) -> tuple[int, int, bool]:
    """将脚本返回的 action 清洗为合法的 (move, turn, fire)。"""
    if not isinstance(raw, dict):
        return (0, 0, False)
    try:
        mv = int(raw.get("move", 0))
    except (TypeError, ValueError):
        mv = 0
    try:
        tn = int(raw.get("turn", 0))
    except (TypeError, ValueError):
        tn = 0
    mv = -1 if mv < 0 else (1 if mv > 0 else 0)
    tn = -1 if tn < 0 else (1 if tn > 0 else 0)
    fire = bool(raw.get("fire", False))
    return (mv, tn, fire)


def _normalize_angle(ang: float) -> float:
    return (ang + math.pi) % math.tau - math.pi


def _closest_point_on_segment(
    px: float, py: float, x1: float, y1: float, x2: float, y2: float
) -> tuple[float, float]:
    vx, vy = x2 - x1, y2 - y1
    seg_len_sq = vx * vx + vy * vy
    if seg_len_sq < 1e-12:
        return (x1, y1)
    t = ((px - x1) * vx + (py - y1) * vy) / seg_len_sq
    t = 0.0 if t < 0.0 else (1.0 if t > 1.0 else t)
    return (x1 + t * vx, y1 + t * vy)


def _ray_segment_hit(
    ax: float, ay: float, bx: float, by: float,
    cx: float, cy: float, dx: float, dy: float,
    eps: float = 1e-9,
) -> tuple[float, float, float, float] | None:
    """
    计算移动线段 AB 与墙体线段 CD 的连续碰撞。
    若命中，返回 (t, nx, ny, u)，其中 (nx, ny) 为朝向 A 一侧的单位法向量。
    """
    rx, ry = bx - ax, by - ay
    sx, sy = dx - cx, dy - cy
    denom = rx * sy - ry * sx
    if abs(denom) < eps:
        return None
    qpx, qpy = cx - ax, cy - ay
    t = (qpx * sy - qpy * sx) / denom
    u = (qpx * ry - qpy * rx) / denom
    if -1e-7 <= t <= 1.0 + 1e-7 and -1e-5 <= u <= 1.0 + 1e-5:
        t_clamped = 0.0 if t < 0.0 else (1.0 if t > 1.0 else t)
        wlen = math.hypot(sx, sy)
        if wlen < eps:
            return None
        # 墙体法向量：选择与入射方向 R 点积为负的一侧（即朝向来向）
        nx, ny = -sy / wlen, sx / wlen
        if rx * nx + ry * ny > 0.0:
            nx, ny = -nx, -ny
        return (t_clamped, nx, ny, u)
    return None


def _segment_circle_hit_t(
    ax: float, ay: float, bx: float, by: float,
    cx: float, cy: float, radius: float,
) -> float | None:
    """连续检测线段 AB 与圆 (cx, cy, radius) 的最早相交参数 t in [0, 1]。"""
    dx, dy = bx - ax, by - ay
    fx, fy = ax - cx, ay - cy
    r_sq = radius * radius

    # 起点已在圆内
    if fx * fx + fy * fy <= r_sq:
        return 0.0

    a = dx * dx + dy * dy
    if a < 1e-12:
        return None
    b = 2.0 * (fx * dx + fy * dy)
    c = fx * fx + fy * fy - r_sq
    disc = b * b - 4.0 * a * c
    if disc < 0.0:
        return None
    sqrt_d = math.sqrt(disc)
    t1 = (-b - sqrt_d) / (2.0 * a)
    if 0.0 <= t1 <= 1.0:
        return t1
    t2 = (-b + sqrt_d) / (2.0 * a)
    if 0.0 <= t2 <= 1.0:
        return t2
    return None


class PhysicsWorld:
    """无界面 2D 坦克动荡物理世界（支持连续防穿墙反弹、尸体抢人头与缩圈）。"""

    def __init__(
        self,
        map_data: dict[str, Any],
        tanks: list[TankState],
        net_score_mode: bool = False,
        posthumous_grace_sec: float = 2.5,
    ) -> None:
        self.map_data = map_data
        self.width: float = float(map_data["width"])
        self.height: float = float(map_data["height"])
        self.walls: list[list[float]] = [
            [float(v) for v in w] for w in map_data["walls"]
        ]

        rules = map_data["rules"]
        self.tank_radius: float = float(rules["tank_radius"])
        self.tank_speed: float = float(rules["tank_speed"])
        self.tank_turn_speed: float = float(rules["tank_turn_speed"])
        self.bullet_speed: float = float(rules["bullet_speed"])
        self.bullet_radius: float = float(rules["bullet_radius"])
        self.max_bounces: int = int(rules["max_bounces"])
        self.max_active_bullets: int = int(rules["max_active_bullets"])
        self.bullet_life: float = float(rules["bullet_life"])
        self.fire_cooldown: float = float(rules["fire_cooldown"])
        self.match_duration: float = float(rules["match_duration"])
        self.tick_rate: int = int(rules["tick_rate"])
        self.dt: float = 1.0 / float(self.tick_rate)

        zone = map_data["zone"]
        self.zone_enabled: bool = bool(zone.get("enabled", True))
        self.zone_center: tuple[float, float] = (
            float(zone["center"][0]),
            float(zone["center"][1]),
        )
        self.zone_initial_radius: float = float(zone["initial_radius"])
        self.zone_current_radius: float = self.zone_initial_radius
        self.zone_min_radius: float = float(zone.get("min_radius", self.tank_radius * 2.2))
        self.zone_start_time: float = float(zone.get("start_time", 60.0))
        self.zone_shrink_speed: float = float(zone.get("shrink_speed", 5.5))

        self.net_score_mode: bool = net_score_mode
        self.posthumous_grace_sec: float = posthumous_grace_sec
        self._grace_elapsed: float = 0.0

        self.tanks: list[TankState] = tanks
        self.tank_by_id: dict[str, TankState] = {t.id: t for t in tanks}
        self.bullets: list[BulletState] = []
        self._next_bullet_id: int = 1

        self.tick: int = 0
        self.elapsed: float = 0.0
        self.phase: str = "normal"
        self.finished: bool = False
        self.finish_reason: str = ""
        self.events: list[dict[str, Any]] = []

    def count_active_bullets(self, owner_id: str) -> int:
        return sum(1 for b in self.bullets if b.owner_id == owner_id)

    def build_state_for(self, tank_id: str) -> dict[str, Any]:
        """构建符合 SPEC.md 契约的明牌每帧 state 字典。"""
        me = self.tank_by_id[tank_id]
        scores_dict = {
            t.id: {
                "kills": t.kills,
                "suicides": t.suicides,
                "alive": t.alive,
                "survival_time": round(t.survival_time, 3),
            }
            for t in self.tanks
            if not t.is_dnf
        }
        return {
            "tick": self.tick,
            "time_remaining": round(max(0.0, self.match_duration - self.elapsed), 3),
            "phase": self.phase,
            "zone": {
                "enabled": self.zone_enabled,
                "center": [round(self.zone_center[0], 2), round(self.zone_center[1], 2)],
                "current_radius": round(self.zone_current_radius, 2),
                "shrink_speed": self.zone_shrink_speed,
                "start_time": self.zone_start_time,
            },
            "map": {
                "width": self.width,
                "height": self.height,
                "walls": self.walls,
                "tank_radius": self.tank_radius,
                "bullet_speed": self.bullet_speed,
                "max_bounces": self.max_bounces,
            },
            "self": {
                "id": me.id,
                "x": round(me.x, 3),
                "y": round(me.y, 3),
                "angle": round(me.angle, 4),
                "cooldown": round(me.cooldown, 3),
                "active_bullets": self.count_active_bullets(me.id),
                "alive": me.alive,
                "kills": me.kills,
                "suicides": me.suicides,
            },
            "enemies": [
                {
                    "id": t.id,
                    "x": round(t.x, 3),
                    "y": round(t.y, 3),
                    "angle": round(t.angle, 4),
                    "alive": t.alive,
                    "kills": t.kills,
                    "suicides": t.suicides,
                }
                for t in self.tanks
                if t.id != tank_id and not t.is_dnf
            ],
            "bullets": [
                {
                    "id": b.id,
                    "owner_id": b.owner_id,
                    "x": round(b.x, 2),
                    "y": round(b.y, 2),
                    "vx": round(b.vx, 2),
                    "vy": round(b.vy, 2),
                    "bounces_left": b.bounces_left,
                    "life_left": round(b.life_left, 3),
                }
                for b in self.bullets
            ],
            "scores": scores_dict,
        }

    def step(self, actions: dict[str, Any]) -> list[dict[str, Any]]:
        """推进固定步长 1 tick，返回本 tick 产生的新事件列表。"""
        if self.finished:
            return []

        tick_events: list[dict[str, Any]] = []
        dt = self.dt
        self.tick += 1
        self.elapsed = self.tick * dt

        # 1. 更新所有存活坦克的移动、旋转与开火
        for t in self.tanks:
            if not t.alive or t.is_dnf:
                continue
            t.survival_time = self.elapsed
            if t.cooldown > 0.0:
                t.cooldown = max(0.0, t.cooldown - dt)

            if t.is_idle_penalty:
                mv, tn, fire = (0, 0, False)
            else:
                mv, tn, fire = _clamp_action(actions.get(t.id))

            if tn != 0:
                t.angle = _normalize_angle(t.angle + float(tn) * self.tank_turn_speed * dt)
            if mv != 0:
                t.x += math.cos(t.angle) * float(mv) * self.tank_speed * dt
                t.y += math.sin(t.angle) * float(mv) * self.tank_speed * dt

        # 2. 解析坦克与墙体及坦克间的碰撞滑行
        self._resolve_tank_collisions()

        # 3. 处理坦克开火（并发上限 5 发，枪口防穿墙检测）
        for t in self.tanks:
            if not t.alive or t.is_dnf or t.is_idle_penalty:
                continue
            _, _, fire = _clamp_action(actions.get(t.id))
            if fire and t.cooldown <= 0.0 and self.count_active_bullets(t.id) < self.max_active_bullets:
                self._spawn_bullet_for_tank(t)
                t.cooldown = self.fire_cooldown

        # 4. 子弹连续运动、墙面反弹与坦克命中判定（含尸体抢人头与自杀）
        bullet_events = self._step_bullets(dt)
        tick_events.extend(bullet_events)

        # 5. 第 60 秒缩圈（激光毒墙）更新与圈外淘汰
        if self.zone_enabled and self.elapsed >= self.zone_start_time:
            self.phase = "shrinking"
            shrink_t = self.elapsed - self.zone_start_time
            self.zone_current_radius = max(
                self.zone_min_radius,
                self.zone_initial_radius - self.zone_shrink_speed * shrink_t,
            )
            zcx, zcy = self.zone_center
            for t in self.tanks:
                if not t.alive or t.is_dnf:
                    continue
                if math.hypot(t.x - zcx, t.y - zcy) > self.zone_current_radius:
                    t.alive = False
                    t.survival_time = self.elapsed
                    ev = {
                        "tick": self.tick,
                        "time": round(self.elapsed, 3),
                        "type": "zone_kill",
                        "victim": t.id,
                        "killer": None,
                        "x": round(t.x, 2),
                        "y": round(t.y, 2),
                    }
                    tick_events.append(ev)

        self.events.extend(tick_events)

        # 6. 提前结算与定时结束判定（保留尸体抢人头滞空弹窗口）
        alive_tanks = [t for t in self.tanks if t.alive and not t.is_dnf]
        alive_count = len(alive_tanks)

        if self.elapsed >= self.match_duration:
            self.finished = True
            self.finish_reason = "timeout"
        elif alive_count == 0:
            self.finished = True
            self.finish_reason = "all_eliminated"
        elif alive_count == 1:
            survivor_id = alive_tanks[0].id
            dead_owner_bullets_flying = any(
                b.owner_id != survivor_id for b in self.bullets
            )
            if not dead_owner_bullets_flying:
                self.finished = True
                self.finish_reason = "last_standing"
            else:
                self._grace_elapsed += dt
                if self._grace_elapsed >= self.posthumous_grace_sec:
                    self.finished = True
                    self.finish_reason = "last_standing"

        return tick_events

    def _resolve_tank_collisions(self) -> None:
        """多轮迭代圆-线段推离与坦克互撞推离，确保坦克平滑贴墙滑行且绝不穿墙。"""
        r = self.tank_radius
        for _ in range(3):
            for t in self.tanks:
                if not t.alive or t.is_dnf:
                    continue
                for w in self.walls:
                    qx, qy = _closest_point_on_segment(t.x, t.y, w[0], w[1], w[2], w[3])
                    dx, dy = t.x - qx, t.y - qy
                    dist_sq = dx * dx + dy * dy
                    if dist_sq < r * r:
                        dist = math.sqrt(dist_sq)
                        if dist > 1e-6:
                            push = r - dist
                            t.x += (dx / dist) * push
                            t.y += (dy / dist) * push
                        else:
                            # 极端中心重合兜底推离
                            wx, wy = w[2] - w[0], w[3] - w[1]
                            wlen = math.hypot(wx, wy)
                            if wlen > 1e-6:
                                t.x += (-wy / wlen) * r
                                t.y += (wx / wlen) * r
                # 外框安全钳制
                t.x = max(r + 0.5, min(self.width - r - 0.5, t.x))
                t.y = max(r + 0.5, min(self.height - r - 0.5, t.y))

            # 坦克之间防重叠
            n = len(self.tanks)
            min_d = r * 2.0
            for i in range(n):
                ti = self.tanks[i]
                if not ti.alive or ti.is_dnf:
                    continue
                for j in range(i + 1, n):
                    tj = self.tanks[j]
                    if not tj.alive or tj.is_dnf:
                        continue
                    dx, dy = tj.x - ti.x, tj.y - ti.y
                    d_sq = dx * dx + dy * dy
                    if d_sq < min_d * min_d:
                        d = math.sqrt(d_sq)
                        if d > 1e-6:
                            overlap = (min_d - d) * 0.5
                            nx, ny = dx / d, dy / d
                            ti.x -= nx * overlap
                            ti.y -= ny * overlap
                            tj.x += nx * overlap
                            tj.y += ny * overlap

    def _spawn_bullet_for_tank(self, tank: TankState) -> None:
        """从炮口发射子弹；若炮口顶墙则立即在墙面正确反射，杜绝贴墙穿墙开火。"""
        dir_x = math.cos(tank.angle)
        dir_y = math.sin(tank.angle)
        muzzle_dist = self.tank_radius + self.bullet_radius + 1.5
        mx = tank.x + dir_x * muzzle_dist
        my = tank.y + dir_y * muzzle_dist
        vx = dir_x * self.bullet_speed
        vy = dir_y * self.bullet_speed
        bounces_left = self.max_bounces
        bounces_used = 0

        # 检测从坦克中心到炮口是否穿透墙体
        earliest_t = 2.0
        best_hit: tuple[float, float, float, float] | None = None
        for w in self.walls:
            hit = _ray_segment_hit(tank.x, tank.y, mx, my, w[0], w[1], w[2], w[3])
            if hit is not None and hit[0] < earliest_t:
                earliest_t = hit[0]
                best_hit = hit

        if best_hit is not None:
            t_hit, nx, ny, _ = best_hit
            hx = tank.x + (mx - tank.x) * t_hit + nx * 0.5
            hy = tank.y + (my - tank.y) * t_hit + ny * 0.5
            dot = vx * nx + vy * ny
            vx = vx - 2.0 * dot * nx
            vy = vy - 2.0 * dot * ny
            mx, my = hx, hy
            bounces_left -= 1
            bounces_used += 1
            if bounces_left < 0:
                return

        b = BulletState(
            id=self._next_bullet_id,
            owner_id=tank.id,
            x=mx,
            y=my,
            vx=vx,
            vy=vy,
            bounces_left=bounces_left,
            life_left=self.bullet_life,
            bounces_used=bounces_used,
            age=0.0,
            trail=[[round(mx, 2), round(my, 2)]],
        )
        self._next_bullet_id += 1
        self.bullets.append(b)

    def _step_bullets(self, dt: float) -> list[dict[str, Any]]:
        """连续射线检测推进所有子弹，绝不穿墙，精确满足入射角等于反射角。"""
        events: list[dict[str, Any]] = []
        hit_r = self.tank_radius + self.bullet_radius
        alive_bullets: list[BulletState] = []

        for b in self.bullets:
            b.life_left -= dt
            if b.life_left <= 0.0:
                continue

            rem_dt = dt
            destroyed = False
            sub_steps = 0

            while rem_dt > 1e-9 and sub_steps < 32:
                sub_steps += 1
                x0, y0 = b.x, b.y
                x1 = x0 + b.vx * rem_dt
                y1 = y0 + b.vy * rem_dt

                # 1. 找到本子步中最早撞上的墙体（同时收集墙角双墙命中）
                min_wall_t = 2.0
                wall_hits: list[tuple[float, float, float]] = []
                for w in self.walls:
                    hit = _ray_segment_hit(x0, y0, x1, y1, w[0], w[1], w[2], w[3])
                    if hit is None:
                        continue
                    wt, nx, ny, _ = hit
                    if wt < min_wall_t - 1e-6:
                        min_wall_t = wt
                        wall_hits = [(wt, nx, ny)]
                    elif abs(wt - min_wall_t) <= 1e-6:
                        wall_hits.append((wt, nx, ny))

                seg_end_t = min_wall_t if wall_hits else 1.0
                seg_x1 = x0 + (x1 - x0) * seg_end_t
                seg_y1 = y0 + (y1 - y0) * seg_end_t

                # 2. 在 [0, seg_end_t] 区间内连续检测是否命中任何存活坦克
                earliest_tank_t = 2.0
                hit_tank: TankState | None = None
                ignore_owner = (b.bounces_used == 0 and b.age < 0.12)

                for t in self.tanks:
                    if not t.alive or t.is_dnf:
                        continue
                    if ignore_owner and t.id == b.owner_id:
                        continue
                    tt = _segment_circle_hit_t(x0, y0, seg_x1, seg_y1, t.x, t.y, hit_r)
                    if tt is not None and tt < earliest_tank_t:
                        earliest_tank_t = tt
                        hit_tank = t

                if hit_tank is not None:
                    hx = x0 + (seg_x1 - x0) * earliest_tank_t
                    hy = y0 + (seg_y1 - y0) * earliest_tank_t
                    b.x, b.y = hx, hy
                    hit_tank.alive = False
                    hit_tank.survival_time = self.elapsed

                    if hit_tank.id == b.owner_id:
                        hit_tank.suicides += 1
                        hit_tank.last_score_tick = self.tick
                        events.append({
                            "tick": self.tick,
                            "time": round(self.elapsed, 3),
                            "type": "suicide",
                            "killer": b.owner_id,
                            "victim": hit_tank.id,
                            "posthumous": False,
                            "x": round(hx, 2),
                            "y": round(hy, 2),
                        })
                    else:
                        shooter = self.tank_by_id.get(b.owner_id)
                        posthumous = False
                        if shooter is not None:
                            posthumous = not shooter.alive
                            shooter.kills += 1
                            shooter.last_score_tick = self.tick
                        events.append({
                            "tick": self.tick,
                            "time": round(self.elapsed, 3),
                            "type": "kill",
                            "killer": b.owner_id,
                            "victim": hit_tank.id,
                            "posthumous": posthumous,
                            "x": round(hx, 2),
                            "y": round(hy, 2),
                        })
                    destroyed = True
                    break

                # 3. 若命中墙体：精确计算反弹并推进剩余时间
                if wall_hits:
                    hx = x0 + (x1 - x0) * min_wall_t
                    hy = y0 + (y1 - y0) * min_wall_t

                    # 合并法向量（区分单面墙反弹 vs 精确命中 90° 墙角）
                    has_horiz = any(abs(ny) > 0.5 for _, _, ny in wall_hits)
                    has_vert = any(abs(nx) > 0.5 for _, nx, _ in wall_hits)

                    if has_horiz and has_vert:
                        # 精确命中两面正交墙交点（墙角）：速度反向并沿合成法向微推
                        sum_nx = sum(nx for _, nx, _ in wall_hits)
                        sum_ny = sum(ny for _, _, ny in wall_hits)
                        nlen = math.hypot(sum_nx, sum_ny)
                        push_nx, push_ny = (sum_nx / nlen, sum_ny / nlen) if nlen > 1e-6 else (0.0, 0.0)
                        b.vx = -b.vx
                        b.vy = -b.vy
                    else:
                        _, nx, ny = wall_hits[0]
                        push_nx, push_ny = nx, ny
                        dot = b.vx * nx + b.vy * ny
                        b.vx = b.vx - 2.0 * dot * nx
                        b.vy = b.vy - 2.0 * dot * ny

                    b.bounces_left -= 1
                    b.bounces_used += 1
                    b.x = hx + push_nx * 0.05
                    b.y = hy + push_ny * 0.05
                    # 钳制回合法地图内，绝对防止数值误差漏出外边界
                    b.x = max(0.05, min(self.width - 0.05, b.x))
                    b.y = max(0.05, min(self.height - 0.05, b.y))
                    b.trail.append([round(b.x, 2), round(b.y, 2)])
                    if len(b.trail) > 10:
                        b.trail.pop(0)

                    consumed = rem_dt * min_wall_t
                    b.age += consumed
                    rem_dt -= consumed
                    if b.bounces_left < 0:
                        destroyed = True
                        break
                else:
                    # 无碰撞，直行完成本步
                    b.x, b.y = x1, y1
                    b.age += rem_dt
                    rem_dt = 0.0

            if not destroyed:
                alive_bullets.append(b)

        self.bullets = alive_bullets
        return events

    def get_rankings(self) -> list[dict[str, Any]]:
        """按 SPEC 胜负与平局顺位生成最终结算榜。"""
        active_tanks = [t for t in self.tanks if not t.is_dnf]
        dnf_tanks = [t for t in self.tanks if t.is_dnf]

        def sort_key(t: TankState) -> tuple[int, int, float, int, int]:
            primary = (t.kills - t.suicides) if self.net_score_mode else t.kills
            return (
                -primary,
                0 if t.alive else 1,
                -t.survival_time,
                t.suicides,
                t.last_score_tick,
            )

        active_tanks.sort(key=sort_key)
        result: list[dict[str, Any]] = []
        for rank_idx, t in enumerate(active_tanks, start=1):
            primary = (t.kills - t.suicides) if self.net_score_mode else t.kills
            result.append({
                "rank": rank_idx,
                "id": t.id,
                "display_name": t.display_name,
                "color": t.color,
                "source_mode": t.source_mode,
                "status_badge": t.status_badge,
                "score": primary,
                "kills": t.kills,
                "suicides": t.suicides,
                "alive": t.alive,
                "survival_time": round(t.survival_time, 2),
                "last_score_tick": t.last_score_tick,
                "timeout_count": t.timeout_count,
                "error_count": t.error_count,
                "dnf": False,
            })

        for t in dnf_tanks:
            result.append({
                "rank": None,
                "id": t.id,
                "display_name": t.display_name,
                "color": t.color,
                "source_mode": t.source_mode,
                "status_badge": t.status_badge or "[TLE]",
                "score": 0,
                "kills": 0,
                "suicides": 0,
                "alive": False,
                "survival_time": 0.0,
                "last_score_tick": 0,
                "timeout_count": t.timeout_count,
                "error_count": t.error_count,
                "dnf": True,
            })
        return result

    def snapshot_frame(self) -> dict[str, Any]:
        """导出精简回放帧快照（供 replay.json 与 Canvas 渲染器使用）。"""
        return {
            "tick": self.tick,
            "t": round(self.elapsed, 3),
            "phase": self.phase,
            "zr": round(self.zone_current_radius, 2),
            "tanks": [
                {
                    "id": t.id,
                    "x": round(t.x, 2),
                    "y": round(t.y, 2),
                    "a": round(t.angle, 3),
                    "alive": t.alive,
                    "k": t.kills,
                    "s": t.suicides,
                }
                for t in self.tanks
                if not t.is_dnf
            ],
            "bullets": [
                {
                    "id": b.id,
                    "o": b.owner_id,
                    "x": round(b.x, 2),
                    "y": round(b.y, 2),
                    "vx": round(b.vx, 1),
                    "vy": round(b.vy, 1),
                    "bl": b.bounces_left,
                }
                for b in self.bullets
            ],
        }
