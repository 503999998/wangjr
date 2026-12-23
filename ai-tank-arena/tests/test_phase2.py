"""Phase 2 端到端接口与网页静态资源验收测试。"""

from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from fastapi.testclient import TestClient
from main import app


def run_phase2_tests() -> None:
    client = TestClient(app)

    # 1. 静态页面与前端脚本
    r_idx = client.get("/")
    assert r_idx.status_code == 200 and "AI 坦克动荡" in r_idx.text
    assert client.get("/static/renderer.js").status_code == 200
    assert client.get("/static/app.js").status_code == 200
    assert client.get("/api/health").json()["ok"] is True
    print("[PASS] 1. 首页与静态资源 (/、renderer.js、app.js、/api/health) 正常响应")

    # 2. 生成新随机地图 & 导出统一参赛 Prompt
    r_map = client.post(
        "/api/maps/new",
        json={"cols": 10, "rows": 8, "num_tanks": 2, "seed": 202602, "zone_enabled": True},
    )
    assert r_map.status_code == 200, r_map.text
    map_payload = r_map.json()
    map_data = map_payload["map"]
    prompt = map_payload["prompt"]
    assert "第一行直接输出完整可运行的 Python 代码块" in prompt
    assert map_data["map_id"] in prompt

    r_prompt = client.get(f"/api/maps/{map_data['map_id']}/prompt")
    assert r_prompt.status_code == 200 and r_prompt.json()["prompt"] == prompt
    print(f"[PASS] 2. 地图生成与 Prompt 导出正常 (map_id={map_data['map_id']}，Prompt 长度={len(prompt)} 字符)")

    # 3. 获取内置靶机
    r_bots = client.get("/api/bots/builtin")
    assert r_bots.status_code == 200
    bots = {b["id"]: b["code"] for b in r_bots.json()["bots"]}
    assert "chaser_bot" in bots and "dummy_spinner" in bots
    print(f"[PASS] 3. 内置靶机读取正常 ({list(bots.keys())})")

    # 4. 脚本校验接口（合法 + 非法导入 + 死循环）
    v_ok = client.post("/api/validate", json={"raw_text": bots["chaser_bot"], "map_data": map_data}).json()
    assert v_ok["ok"] is True
    v_syn = client.post("/api/validate", json={"raw_text": "import os\ndef decide(s): return {}", "map_data": map_data}).json()
    assert v_syn["ok"] is False and v_syn["error_type"] == "SYN"
    v_tle = client.post("/api/validate", json={"raw_text": "def decide(s):\n    while True:\n        pass", "map_data": map_data}).json()
    assert v_tle["ok"] is False and v_tle["error_type"] == "TLE"
    print(f"[PASS] 4. /api/validate 校验接口通过（合法脚本均值 {v_ok['avg_ms']}ms，恶意脚本精准拦为 SYN/TLE）")

    # 5. 运行对战 & 读取历史回放列表与回放详情
    r_match = client.post(
        "/api/matches/run",
        json={
            "map_data": map_data,
            "timeout_policy": "dnf",
            "net_score_mode": False,
            "slots": [
                {
                    "slot_id": "tank_1",
                    "display_name": "ChaserBot",
                    "source_mode": "manual",
                    "status": "ready",
                    "status_badge": "[手动导入]",
                    "script_code": bots["chaser_bot"],
                },
                {
                    "slot_id": "tank_2",
                    "display_name": "DummySpinner",
                    "source_mode": "manual",
                    "status": "ready",
                    "status_badge": "[手动导入]",
                    "script_code": bots["dummy_spinner"],
                },
            ],
        },
    )
    assert r_match.status_code == 200, r_match.text
    replay = r_match.json()
    match_id = replay["match_id"]
    assert len(replay["frames"]) >= 2

    r_list = client.get("/api/replays")
    assert r_list.status_code == 200
    assert any(item["match_id"] == match_id for item in r_list.json()["replays"])

    r_detail = client.get(f"/api/replays/{match_id}")
    assert r_detail.status_code == 200 and r_detail.json()["match_id"] == match_id
    print(
        f"[PASS] 5. /api/matches/run 与 /api/replays 闭环通过：{replay['result']['headline']} | "
        f"耗时 {replay['result']['sim_wall_ms']}ms | 帧数 {len(replay['frames'])}"
    )
    print("\n=== ALL PHASE 2 ACCEPTANCE TESTS PASSED ===")


if __name__ == "__main__":
    run_phase2_tests()
