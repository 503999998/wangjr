"""Phase 1 必测验收套件（严格对照 SPEC.md 第六节验收项）。"""

from __future__ import annotations

import math
import sys
from pathlib import Path

# 确保 ai-tank-arena 根目录在 sys.path 中
ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from engine.map_gen import (
    _build_adjacency,
    can_hit_within_one_bounce,
    generate_map,
    save_map,
)
from engine.physics import BulletState, PhysicsWorld, TankState
from engine.runner import run_match
from sandbox.validator import validate_bot_code


def test_50_maps_connectivity_and_safe_spawns() -> None:
    """验收项 1：连续生成 50 张随机地图，验证 100% 连通且任意两出生点无直瞄/1次反弹互杀。"""
    for i in range(50):
        cols = 10 if i % 2 == 0 else 12
        rows = 8 if i % 2 == 0 else 9
        num_tanks = 2 + (i % 7)  # 覆盖 2 到 8 辆坦克
        m = generate_map(cols=cols, rows=rows, num_tanks=num_tanks, seed=1000 + i)
        walls = m["walls"]
        cell = m["cell_size"]
        tank_r = m["rules"]["tank_radius"]

        # 通过物理射线校验所有格子 100% 连通
        from collections import deque

        def cell_open(c1: int, r1: int, c2: int, r2: int) -> bool:
            p1 = ((c1 + 0.5) * cell, (r1 + 0.5) * cell)
            p2 = ((c2 + 0.5) * cell, (r2 + 0.5) * cell)
            for w in walls:
                # 线段相交检查
                rx, ry = p2[0] - p1[0], p2[1] - p1[1]
                sx, sy = w[2] - w[0], w[3] - w[1]
                denom = rx * sy - ry * sx
                if abs(denom) < 1e-9:
                    continue
                qpx, qpy = w[0] - p1[0], w[1] - p1[1]
                t = (qpx * sy - qpy * sx) / denom
                u = (qpx * ry - qpy * rx) / denom
                if 1e-4 < t < 1.0 - 1e-4 and -1e-4 <= u <= 1.0 + 1e-4:
                    return False
            return True

        visited = {(0, 0)}
        q = deque([(0, 0)])
        while q:
            cx, cy = q.popleft()
            for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                nx, ny = cx + dx, cy + dy
                if 0 <= nx < cols and 0 <= ny < rows and (nx, ny) not in visited:
                    if cell_open(cx, cy, nx, ny):
                        visited.add((nx, ny))
                        q.append((nx, ny))
        assert len(visited) == cols * rows, f"地图 #{i} 未全连通: {len(visited)}/{cols * rows}"

        spawns = m["spawns"]
        assert len(spawns) == num_tanks
        for a in range(len(spawns)):
            for b in range(a + 1, len(spawns)):
                pa = (spawns[a]["x"], spawns[a]["y"])
                pb = (spawns[b]["x"], spawns[b]["y"])
                assert not can_hit_within_one_bounce(pa, pb, walls, tank_radius=tank_r), (
                    f"地图 #{i} 出生点 {a} 与 {b} 存在直瞄或 1 次反弹互杀风险!"
                )
    print("[PASS] 1. 连通性与安全出生点测试：50 张随机地图（2–8 辆坦克）100% 连通且无直瞄/单次反弹互杀")


def test_high_speed_bullet_no_tunneling_and_reflection() -> None:
    """验收项 2：极大速度斜射薄墙与墙角，验证零穿墙且入射角严格等于反射角。"""
    box_map = {
        "map_id": "test_box",
        "seed": 1,
        "cols": 2,
        "rows": 2,
        "cell_size": 100.0,
        "width": 200.0,
        "height": 200.0,
        "walls": [
            [0.0, 0.0, 200.0, 0.0],
            [0.0, 200.0, 200.0, 200.0],
            [0.0, 0.0, 0.0, 200.0],
            [200.0, 0.0, 200.0, 200.0],
            # 中间一面薄内墙
            [100.0, 0.0, 100.0, 200.0],
        ],
        "spawns": [],
        "zone": {"enabled": False, "center": [100.0, 100.0], "initial_radius": 300.0, "start_time": 60.0, "shrink_speed": 5.0},
        "rules": {
            "tank_radius": 14.0,
            "tank_speed": 135.0,
            "tank_turn_speed": 3.2,
            "bullet_speed": 6000.0,  # 极速：单 tick 移动 100px = 整整一格！
            "bullet_radius": 3.5,
            "max_bounces": 20,
            "max_active_bullets": 5,
            "bullet_life": 8.0,
            "fire_cooldown": 0.28,
            "match_duration": 150.0,
            "tick_rate": 60,
        },
    }
    tanks = [
        TankState(id="t1", display_name="A", x=25.0, y=175.0, angle=0.0),
        TankState(id="t2", display_name="B", x=175.0, y=175.0, angle=math.pi),
    ]
    world = PhysicsWorld(box_map, tanks)

    # 在左半区 (x in [0, 100]) 发射一发 35° 超高速斜射子弹
    ang = math.radians(35.0)
    spd = 6000.0
    init_vx, init_vy = math.cos(ang) * spd, math.sin(ang) * spd
    b = BulletState(
        id=1, owner_id="t1", x=50.0, y=50.0,
        vx=init_vx, vy=init_vy, bounces_left=20, life_left=5.0,
    )
    world.bullets.append(b)

    # 连续运行 10 tick（每 tick 飞 100px 并多次碰撞薄墙/墙角）
    for _ in range(10):
        world.step({})
        for cb in world.bullets:
            # 绝不能穿透 x=100 薄内墙进入右半区，也不能穿出外框
            assert 0.0 < cb.x < 100.0, f"高速子弹穿透薄内墙或外框! x={cb.x}"
            assert 0.0 < cb.y < 200.0, f"高速子弹穿出上下外框! y={cb.y}"
            # 验证入射角 == 反射角：正交墙反弹后 |vx|、|vy| 守恒，速度模长守恒
            assert abs(abs(cb.vx) - abs(init_vx)) < 1e-4, f"反射角偏差 vx: {cb.vx} vs {init_vx}"
            assert abs(abs(cb.vy) - abs(init_vy)) < 1e-4, f"反射角偏差 vy: {cb.vy} vs {init_vy}"
            assert abs(math.hypot(cb.vx, cb.vy) - spd) < 1e-3

    # 额外验证精确 45° 射向左上墙角 (0, 0) 绝不穿角且完全反向反弹
    world2 = PhysicsWorld(box_map, tanks)
    b_corner = BulletState(
        id=2, owner_id="t1", x=40.0, y=40.0,
        vx=-4000.0, vy=-4000.0, bounces_left=10, life_left=5.0,
    )
    world2.bullets.append(b_corner)
    world2.step({})
    assert len(world2.bullets) == 1
    bc = world2.bullets[0]
    assert 0.0 < bc.x < 100.0 and 0.0 < bc.y < 200.0, f"墙角穿墙: ({bc.x}, {bc.y})"
    assert bc.vx > 0.0 and bc.vy > 0.0, f"墙角未正确反向反弹: ({bc.vx}, {bc.vy})"

    print("[PASS] 2. 防穿墙与墙角反射测试：6000px/s 极速斜射薄墙及 90° 墙角零穿透，入射角=反射角误差 <1e-4")


def test_posthumous_kill_and_early_settlement() -> None:
    """验收项 3：尸体抢人头测试 — A 射出反弹弹后被 B 击杀，滞空弹反弹击杀 B，击杀归 A 且正确结算。"""
    arena = {
        "map_id": "test_posthumous",
        "seed": 2,
        "cols": 4,
        "rows": 2,
        "cell_size": 100.0,
        "width": 400.0,
        "height": 200.0,
        "walls": [
            [0.0, 0.0, 400.0, 0.0],
            [0.0, 200.0, 400.0, 200.0],
            [0.0, 0.0, 0.0, 200.0],
            [400.0, 0.0, 400.0, 200.0],
        ],
        "spawns": [],
        "zone": {"enabled": False, "center": [200.0, 100.0], "initial_radius": 500.0, "start_time": 60.0, "shrink_speed": 5.0},
        "rules": {
            "tank_radius": 14.0,
            "tank_speed": 135.0,
            "tank_turn_speed": 3.2,
            "bullet_speed": 320.0,
            "bullet_radius": 3.5,
            "max_bounces": 6,
            "max_active_bullets": 5,
            "bullet_life": 8.0,
            "fire_cooldown": 0.28,
            "match_duration": 150.0,
            "tick_rate": 60,
        },
    }
    tank_a = TankState(id="tank_A", display_name="A", x=80.0, y=100.0, angle=0.0)
    tank_b = TankState(id="tank_B", display_name="B", x=300.0, y=100.0, angle=math.pi)
    world = PhysicsWorld(arena, [tank_a, tank_b], posthumous_grace_sec=3.0)

    # B 的近距离子弹立刻先击杀 A
    world.bullets.append(
        BulletState(id=10, owner_id="tank_B", x=102.0, y=100.0, vx=-320.0, vy=0.0, bounces_left=5, life_left=5.0)
    )
    # A 提前发出的上墙反弹弹：先向上偏右击中 y=0 顶墙，反射后精准命中 B (300, 100)
    # 从 (100, 100) 经 (200, 0) 反弹至 (300, 100)，方向向量 (1, -1)
    spd = 320.0 / math.sqrt(2.0)
    world.bullets.append(
        BulletState(id=11, owner_id="tank_A", x=100.0, y=100.0, vx=spd, vy=-spd, bounces_left=5, life_left=5.0)
    )

    for _ in range(180):
        world.step({})
        if world.finished:
            break

    assert world.finished, "提前结算未触发"
    assert not tank_a.alive and not tank_b.alive, "双方应均已阵亡"
    assert tank_b.kills == 1, f"B 应计 1 杀，实际 {tank_b.kills}"
    assert tank_a.kills == 1, f"A 尸体抢人头应计 1 杀，实际 {tank_a.kills}"
    posthumous_events = [e for e in world.events if e["type"] == "kill" and e.get("posthumous")]
    assert len(posthumous_events) == 1 and posthumous_events[0]["killer"] == "tank_A", "未记录尸体击杀事件"
    assert world.finish_reason == "all_eliminated"
    print("[PASS] 3. 尸体抢人头与提前结算测试：A 阵亡后滞空反弹弹击杀 B，击杀准确归属 A 并立即结算")


def test_malicious_and_broken_scripts_isolation() -> None:
    """验收项 4：坏脚本隔离测试（死循环 / import os / 缺 decide / 缺字段返回值）。"""
    sample_map = generate_map(cols=10, rows=8, num_tanks=2, seed=2026)

    # 4.1 死循环脚本
    r_loop = validate_bot_code("def decide(state):\n    while True:\n        pass\n", sample_map=sample_map)
    assert not r_loop["ok"] and r_loop["error_type"] == "TLE", f"死循环未被拦截: {r_loop}"

    # 4.2 非法模块导入
    r_os = validate_bot_code("import os\ndef decide(state):\n    return {'move': 0, 'turn': 0, 'fire': False}\n", sample_map=sample_map)
    assert not r_os["ok"] and r_os["error_type"] == "SYN", f"import os 未被拦截: {r_os}"

    # 4.3 缺少 decide 函数
    r_no_fn = validate_bot_code("def wrong_name(state):\n    return {}\n", sample_map=sample_map)
    assert not r_no_fn["ok"] and r_no_fn["error_type"] == "SYN", f"缺 decide 未被拦截: {r_no_fn}"

    # 4.4 返回缺失字段的脚本（应能平滑补默认不崩溃）
    r_partial = validate_bot_code("def decide(state):\n    return {'move': 1}\n", sample_map=sample_map)
    assert r_partial["ok"], f"缺失字段容错失败: {r_partial}"

    # 4.5 返回非法类型（非 dict）
    r_bad_ret = validate_bot_code("def decide(state):\n    return 'invalid'\n", sample_map=sample_map)
    assert not r_bad_ret["ok"] and r_bad_ret["error_type"] == "SYN", f"非法返回类型未拦截: {r_bad_ret}"

    # 4.6 带 Markdown 围栏与说明文字的代码提取
    fenced = "```python\ndef decide(state):\n    return {'move': 0, 'turn': 1, 'fire': False}\n```\n这是后置思路说明。"
    r_fence = validate_bot_code(fenced, sample_map=sample_map)
    assert r_fence["ok"], f"Markdown 围栏剥离失败: {r_fence}"

    print("[PASS] 4. 恶搞/坏脚本隔离测试：死循环(TLE)、import os(SYN)、缺 decide(SYN)、缺字段容错、围栏清洗全部通过")


def test_tle_policies() -> None:
    """验收项 5：超时策略测试 — 1v1 WIN by TLE、4 人 DNF 不刷出木桩、不足 2 人终止。"""
    chaser_code = (ROOT / "bots" / "chaser_bot.py").read_text(encoding="utf-8")
    spinner_code = (ROOT / "bots" / "dummy_spinner.py").read_text(encoding="utf-8")

    # 5.1 1v1 一方 TLE -> 直接判对方 WIN by TLE，且不刷出送分木桩
    m2 = generate_map(cols=10, rows=8, num_tanks=2, seed=3001)
    rep_1v1 = run_match(
        m2,
        [
            {"slot_id": "tank_1", "display_name": "DeepSeek", "source_mode": "api", "status": "ready", "status_badge": "[API · 25s]", "script_code": chaser_code},
            {"slot_id": "tank_2", "display_name": "SlowModel", "source_mode": "api", "status": "TLE", "script_code": ""},
        ],
        timeout_policy="dnf",
    )
    assert rep_1v1["result"]["finish_reason"] == "win_by_tle"
    assert "WIN by TLE" in rep_1v1["result"]["headline"]
    assert len(rep_1v1["frames"][0]["tanks"]) == 1, "DNF 槽位不应刷入地图"
    assert any(r["dnf"] and "TLE" in r["status_badge"] for r in rep_1v1["rankings"])

    # 5.2 4 人混战 1 人 TLE -> DNF 不刷出，其余 3 辆车正常开战
    m4 = generate_map(cols=10, rows=8, num_tanks=4, seed=3002, match_duration=15.0)
    rep_4p = run_match(
        m4,
        [
            {"slot_id": "tank_1", "display_name": "ChaserA", "source_mode": "manual", "status": "ready", "script_code": chaser_code},
            {"slot_id": "tank_2", "display_name": "SpinnerB", "source_mode": "manual", "status": "ready", "script_code": spinner_code},
            {"slot_id": "tank_3", "display_name": "SpinnerC", "source_mode": "manual", "status": "ready", "script_code": spinner_code},
            {"slot_id": "tank_4", "display_name": "TimeoutD", "source_mode": "api", "status": "TLE", "script_code": ""},
        ],
        timeout_policy="dnf",
    )
    assert rep_4p["result"]["status"] == "completed"
    assert len(rep_4p["frames"][0]["tanks"]) == 3, "4 人局 1 人 DNF 时地图应只有 3 辆车"
    assert sum(1 for r in rep_4p["rankings"] if r["dnf"]) == 1

    # 5.3 4 人混战 3 人 TLE -> 有效车辆少于 2 辆，终止提示重开
    rep_abort = run_match(
        m4,
        [
            {"slot_id": "tank_1", "display_name": "OnlyOne", "source_mode": "manual", "status": "ready", "script_code": chaser_code},
            {"slot_id": "tank_2", "display_name": "T2", "source_mode": "api", "status": "TLE", "script_code": ""},
            {"slot_id": "tank_3", "display_name": "T3", "source_mode": "api", "status": "ERR", "script_code": ""},
            {"slot_id": "tank_4", "display_name": "T4", "source_mode": "api", "status": "SYN", "script_code": ""},
        ],
        timeout_policy="dnf",
    )
    assert rep_abort["result"]["status"] == "aborted"
    print("[PASS] 5. 超时策略测试：1v1 WIN by TLE、4 人 DNF 防刷木桩、有效人数 <2 终止全部通过")


def test_generate_first_full_replay() -> None:
    """Phase 1 端到端闭环：校验内置测试脚本并跑出第一份完整 replay.json。"""
    chaser_code = (ROOT / "bots" / "chaser_bot.py").read_text(encoding="utf-8")
    spinner_code = (ROOT / "bots" / "dummy_spinner.py").read_text(encoding="utf-8")

    m = generate_map(cols=10, rows=8, num_tanks=2, seed=20261223)
    v1 = validate_bot_code(chaser_code, sample_map=m)
    v2 = validate_bot_code(spinner_code, sample_map=m)
    assert v1["ok"] and v2["ok"], f"内置靶机未通过校验: {v1}, {v2}"

    map_path = save_map(m, ROOT / "maps")
    replay = run_match(
        m,
        [
            {
                "slot_id": "tank_1",
                "display_name": "ChaserBot",
                "source_mode": "manual",
                "status": "ready",
                "status_badge": "[手动导入]",
                "script_code": v1["cleaned_code"],
            },
            {
                "slot_id": "tank_2",
                "display_name": "DummySpinner",
                "source_mode": "manual",
                "status": "ready",
                "status_badge": "[手动导入]",
                "script_code": v2["cleaned_code"],
            },
        ],
        out_dir=ROOT / "replays",
    )
    replay_path = ROOT / "replays" / f"{replay['match_id']}.json"
    assert map_path.exists() and replay_path.exists()
    assert len(replay["frames"]) >= 2
    res = replay["result"]
    print(
        f"[PASS] 6. 首份完整对战闭环：{res['headline']} | 原因={res['finish_reason']} | "
        f"局内时长={res['duration_sec']}s ({res['total_ticks']} ticks) | 模拟耗时={res['sim_wall_ms']}ms | "
        f"回放帧数={len(replay['frames'])} | 文件={replay_path.name}"
    )


if __name__ == "__main__":
    test_50_maps_connectivity_and_safe_spawns()
    test_high_speed_bullet_no_tunneling_and_reflection()
    test_posthumous_kill_and_early_settlement()
    test_malicious_and_broken_scripts_isolation()
    test_tle_policies()
    test_generate_first_full_replay()
    print("\n=== ALL PHASE 1 ACCEPTANCE TESTS PASSED ===")
