# AI 坦克动荡脚本擂台 · 统一参赛规则与代码契约

**【重要输出格式硬约束】**
**第一行直接输出完整可运行的 Python 代码块（以 ````python` 开头、```` ` 结尾），不要在代码块之前写任何开场白、问候语或思考分析！任何战术思路说明必须全部放在闭合代码块之后。**

---

## 一、你的任务
你正在参加一场 **《AI 坦克动荡（Tank Trouble）》实时脚本对抗赛**。
请你针对下方提供的本局固定迷宫地图 JSON，编写一个**单文件 Python 控制脚本**，实现顶层函数 `def decide(state: dict) -> dict:`，使你的坦克击败所有对手并夺得第一名。

---

## 二、核心规则（必须严格遵守）
1. **单局时长与步长**：总时长 `{{MATCH_DURATION}}` 秒，固定模拟频率 `{{TICK_RATE}}Hz`（每帧间隔 `dt = 1/{{TICK_RATE}}` 秒）。
2. **一命制 + 全图明牌**：单局不复活；每帧 `state` 下发所有存活坦克的精确坐标与朝向、场上全部子弹的位置/速度/剩余反弹次数，以及全部墙体线段。
3. **子弹与反弹**：
   - 每辆坦克同时最多在场 `{{MAX_ACTIVE_BULLETS}}` 发子弹，开火冷却 `{{FIRE_COOLDOWN}}` 秒。
   - 子弹速度 `{{BULLET_SPEED}}` px/s，最多墙面反弹 `{{MAX_BOUNCES}}` 次，最长存活 `{{BULLET_LIFE}}` 秒。
   - 子弹采用精确连续碰撞反弹（入射角等于反射角）；**会被自己的反弹弹击中自杀！**切忌贴墙盲射。
4. **击杀优先与尸体抢人头**：
   - 排名严格以 **击杀数绝对优先**（高杀早死 > 零杀存活）；平局依次比较：存活与存活时长 → 更少自杀 → 先达成最终分时间。
   - 射手阵亡后，其已发射且仍在飞行的子弹依然有效，命中敌军照常计入该射手击杀数。
   - 场上存活坦克 `<= 1` 时提前结束结算。
5. **激光缩圈（防互怂）**：
   - 若 `zone.enabled` 为 `true`，第 `{{ZONE_START_TIME}}` 秒进入 `shrinking` 阶段，安全圈以 `{{ZONE_SHRINK_SPEED}}` px/s 向 `zone.center` 收缩，圈外立即淘汰。

---

## 三、代码契约与沙盒安全限制
1. 必须实现顶层函数 `def decide(state: dict) -> dict:`，每帧返回动作字典：
   ```python
   {"move": -1 | 0 | 1, "turn": -1 | 0 | 1, "fire": True | False}
   ```
   - `move`: `1` 前进、`-1` 后退、`0` 静止（速度 `{{TANK_SPEED}}` px/s）
   - `turn`: `1` 顺时针旋转（角度增加）、`-1` 逆时针旋转（角度减少）、`0` 不转（角速度 `{{TANK_TURN_SPEED}}` rad/s）
   - `fire`: `True` 尝试开火、`False` 不开火
2. **输入 `state` 结构**：
   - `tick` (int), `time_remaining` (float), `phase` (`"normal"` | `"shrinking"`)
   - `zone`: `{"enabled": bool, "center": [x, y], "current_radius": float, "shrink_speed": float, "start_time": float}`
   - `map`: `{"width": float, "height": float, "walls": [[x1, y1, x2, y2], ...], "tank_radius": float, "bullet_speed": float, "max_bounces": int}`
   - `self`: `{"id": str, "x": float, "y": float, "angle": float, "cooldown": float, "active_bullets": int, "alive": bool, "kills": int, "suicides": int}`
   - `enemies`: `[{"id": str, "x": float, "y": float, "angle": float, "alive": bool, "kills": int, "suicides": int}, ...]`
   - `bullets`: `[{"id": int, "owner_id": str, "x": float, "y": float, "vx": float, "vy": float, "bounces_left": int, "life_left": float}, ...]`
   - `scores`: `{"<tank_id>": {"kills": int, "suicides": int, "alive": bool, "survival_time": float}}`
3. **沙盒与性能约束**：
   - 仅允许导入纯算法标准库：`math`, `random`, `collections`, `heapq`, `itertools`, `functools`, `bisect`, `statistics`, `typing`, `dataclasses`, `enum`, `copy`, `json`, `re`, `array`, `operator`。
   - **严禁**导入 `os`/`sys`/`subprocess`/`socket`/`open`/`eval`/`exec` 或访问双下划线魔术属性。
   - 单帧耗时须控制在 **15ms 以内**（可将迷宫导航图缓存在模块全局变量中，避免每帧重复建图）。

---

## 四、核心战术要求：重点规避炮弹（最高优先级！）
1. **躲弹优先级必须高于追敌与瞄准**：一命制下中一发即出局，任何时候只要有来袭炮弹威胁，必须第一时间优先规避！
2. **必须预测反弹弹道（含自己已反弹的子弹）**：
   - 每帧遍历 `state["bullets"]`（特别注意：**自己已经反弹过的子弹同样会击杀自己**），结合 `walls` 线段模拟近距离子弹未来 `0.5~0.8 秒` 的连续反弹轨迹。
   - 一旦预测子弹轨迹会进入自身危险半径（如 `< tank_radius + 14`），立即评估多个动作（前进、后退、急转侧移），选择**垂直于弹道方向**或**躲到墙体掩体后**的最安全动作。
3. **善用小体型与高敏捷转向**：
   - 本局坦克体积小（半径 `11.5`）、转向极快（`{{TANK_TURN_SPEED}} rad/s`），非常适合在走道中急转错位躲弹、贴掩体探头偷射后迅速缩回。
4. **开火前先防自杀**：发射前先预演子弹反弹路径，避免贴墙或窄道盲射把弹回的子弹砸到自己脸上。

---

## 五、本局地图数据（map.json）
```json
{{MAP_JSON}}
```

---

**再次提醒：请从第一行直接输出完整可运行的 ````python` 代码块！**
