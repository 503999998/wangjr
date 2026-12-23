"""实时人机对战（纯单手鼠标 WebSocket 操控 vs AI 脚本）端到端验收测试。"""

from __future__ import annotations

import math
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from fastapi.testclient import TestClient

from engine.map_gen import generate_map
from main import REPLAYS_DIR, app


def test_live_mouse_websocket() -> None:
    client = TestClient(app)
    m = generate_map(cols=10, rows=8, num_tanks=2, seed=202604)
    spinner_code = (ROOT / "bots" / "dummy_spinner.py").read_text(encoding="utf-8")

    with client.websocket_connect("/ws/live") as ws:
        ws.send_json({
            "type": "start",
            "map_data": m,
            "timeout_policy": "dnf",
            "net_score_mode": False,
            "slots": [
                {
                    "slot_id": "tank_1",
                    "display_name": "玩家鼠标",
                    "source_mode": "human",
                    "status": "ready",
                    "status_badge": "[玩家鼠标]",
                },
                {
                    "slot_id": "tank_2",
                    "display_name": "DummySpinner",
                    "source_mode": "manual",
                    "status": "ready",
                    "status_badge": "[手动导入]",
                    "script_code": spinner_code,
                },
            ],
        })

        init_msg = ws.receive_json()
        assert init_msg["type"] == "init"
        assert init_msg["human_id"] == "tank_1"
        assert init_msg["meta"]["tank_1"]["status_badge"] == "[玩家鼠标]"
        match_id = init_msg["match_id"]

        sp0 = m["spawns"][0]
        init_x, init_y, init_a = float(sp0["x"]), float(sp0["y"]), float(sp0["angle"])
        # 把鼠标放在坦克初始朝向前方偏右 0.4 弧度、距离 120px 处；不按右键也应自动跟随前进，同时按左键开火
        target_mx = init_x + math.cos(init_a + 0.4) * 120.0
        target_my = init_y + math.sin(init_a + 0.4) * 120.0
        ws.send_json({
            "type": "input",
            "mx": target_mx,
            "my": target_my,
            "lmb": True,
            "rmb": False,
            "mmb": False,
            "kb_move": 0,
        })

        moved = False
        turned = False
        fired_bullet = False
        frames_seen = 0
        for _ in range(25):
            msg = ws.receive_json()
            if msg["type"] == "frame":
                frames_seen += 1
                fr = msg["frame"]
                me = next(t for t in fr["tanks"] if t["id"] == "tank_1")
                if math.hypot(me["x"] - init_x, me["y"] - init_y) > 2.0:
                    moved = True
                if abs(me["a"] - init_a) > 0.05:
                    turned = True
                if any(b["o"] == "tank_1" for b in fr["bullets"]):
                    fired_bullet = True
            elif msg["type"] == "finished":
                break

        ws.send_json({"type": "abort"})
        # 等待服务端落盘并回传 finished 包
        for _ in range(10):
            fin = ws.receive_json()
            if fin.get("type") == "finished":
                break

    assert frames_seen >= 5, f"未收到足够实时帧: {frames_seen}"
    assert turned, "玩家坦克未响应鼠标瞄准转向"
    assert moved, "玩家坦克未响应右键前进"
    assert fired_bullet, "玩家坦克未响应左键开火"
    replay_file = REPLAYS_DIR / f"{match_id}.json"
    assert replay_file.exists(), "实时对战结束未自动落盘 replay.json"
    print(
        f"[PASS] 实时鼠标人机对战验收通过：收到 {frames_seen} 帧，"
        f"鼠标转向={turned}、右键前进={moved}、左键开火={fired_bullet}，战报已保存至 {replay_file.name}"
    )


if __name__ == "__main__":
    test_live_mouse_websocket()
    print("\n=== LIVE MOUSE MODE TEST PASSED ===")
