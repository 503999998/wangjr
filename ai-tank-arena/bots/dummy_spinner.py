"""内置基础靶机：缓慢巡逻旋转并间隔开火。"""

import math


def decide(state: dict) -> dict:
    me = state["self"]
    tick = state["tick"]
    zone = state["zone"]

    # 若缩圈接近自己，先向安全圈中心靠拢
    zx, zy = zone["center"]
    dist_z = math.hypot(me["x"] - zx, me["y"] - zy)
    if state["phase"] == "shrinking" and dist_z > zone["current_radius"] * 0.72:
        desired = math.atan2(zy - me["y"], zx - me["x"])
        diff = (desired - me["angle"] + math.pi) % math.tau - math.pi
        turn = 1 if diff > 0.12 else (-1 if diff < -0.12 else 0)
        return {"move": 1 if abs(diff) < 0.8 else 0, "turn": turn, "fire": False}

    # 常规巡逻旋转并间歇性试探开火
    turn = 1 if (tick // 90) % 2 == 0 else -1
    move = 1 if (tick % 120) < 75 else 0
    fire = (tick % 45 == 0) and me["cooldown"] <= 0.0 and me["active_bullets"] < 2
    return {"move": move, "turn": turn, "fire": fire}
