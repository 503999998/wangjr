# AI Game Arena — 双边塔防 AI 对垒 & AI 坦克动荡脚本擂台

> 一个开箱即用、可视化、零门槛的 **大模型实战策略对战合集**（BYOK：用户自填 API Key 或本地 Ollama），支持 **AI vs AI**、**人机单挑大模型** 与 **混编擂台**。

本项目包含两个相互独立、互不干扰的完整板块：

| 板块 | 位置 | 技术栈 | 核心玩法 |
| --- | --- | --- | --- |
| **1. 双边自由塔防 · AI 对垒竞技场** | 仓库根目录 (`project.godot`) | Godot 4.8 (GDScript, Forward Plus) | 32×10 自由布阵、双边同步盲选、智能加权流场、3×3 空袭、实时采访 AI 聊天 |
| **2. AI 坦克动荡 · 脚本擂台** | [`ai-tank-arena/`](ai-tank-arena/) | Python 3.11+ / FastAPI / HTML5 Canvas | 随机连通迷宫、限时产出 Python 脚本、隔离沙盒 60Hz 反弹模拟、纯鼠标实时人机对战 |

---

## 板块一：双边自由塔防 · AI 对垒竞技场（Godot 4.8）

### 特性亮点
- **全图自由布阵 & 智能流场寻路**：蓝红双边在 `32 × 10` 战场各自半场自由放置 **9 种防御设施**（速射、范围炮、减速、中毒、穿透、回旋镖、火炉、路障、拒马）与派遣 **6 种进攻部队**（小兵、突击车、自爆车、装甲车、主战坦克、重装巨坦），双方士兵互不打架，沿车道粘性加权 Dijkstra 流场自主决策绕路或强拆。
- **游戏内填写 API & 规则说明书**：无需改代码！打开顶部 **【AI 设置】** 即可为蓝红双方独立配置外部大模型 API（支持 OpenAI 兼容 / Gemini 原生 / Claude 原生 / 本地 Ollama，支持可选本地代理）、内置「铁桶防反」脚本 AI 或玩家手动操作；开局前自动向外部 AI 下发完整规则说明书。
- **赛中 AI 对话窗（按 `T`）**：随时在右侧呼出聊天窗，像平常聊天一样询问蓝方或红方 AI 这一回合的想法。
- **盲选迷雾 & 攻防平衡**：玩家操控一方时，回合开始前对手半场完全笼罩战争迷雾；支持 1x/2x/5x 倍速、第 2 回合解锁 3×3 比例破防空袭、第 4 回合起进攻军工科技递增。

### 快速启动（板块一）
1. 使用 **Godot 4.8（标准版）** 打开仓库根目录下的 `project.godot`（渲染器锁定为 `Forward Plus`）。
2. 按 `F5` 运行，点击 **【AI 设置 / 填写 API】** 配置蓝红阵营（密钥仅保存在本地 `ai_config.json`，已加入 `.gitignore`）。
3. 也可参考 [`ai_config.example.json`](ai_config.example.json) 了解配置格式。

---

## 板块二：AI 坦克动荡 · 脚本擂台（Python + Web）

### 特性亮点
- **全连通随机迷宫 + 严格防穿墙反弹物理**：DFS 迷宫生成 + 15%–35% 拆墙造环 + 镜像反射法校验无直瞄/无单次反弹出生点；60Hz 连续线段碰撞反弹、并发 5 发子弹、尸体抢人头、反弹自杀与 60s 激光缩圈。
- **手动 / API / 玩家鼠标三模式混编（2–8 槽位）**：
  - **手动导入**：一键复制已注入地图 JSON 的统一参赛 Prompt，粘贴任意网页端 AI 产出的 Python 代码或直接拖入 `.py` 文件。
  - **API 自动流式**：并发调用 OpenAI 兼容接口（DeepSeek / 通义千问 / OpenAI / Gemini / 硅基流动 / 本地 Ollama），SSE 实时展示字符进度，自动区分 `TLE` / `ERR`（自动重试 1 次）/ `SYN`（报错回传自动修稿），支持严格 5 分钟或宽松计时模式。
  - **玩家纯鼠标实时参战**：基于 60Hz WebSocket 与 AI 脚本同场竞技——**移动鼠标自动跟随前进、左键开火、右键原地刹车架枪、中键后退**，结束后自动保存回放。
- **Windows 兼容隔离沙盒**：AST 白名单安全检查 + 独立子进程 + 墙钟单帧超时保护（不使用 `signal.SIGALRM`），拦截死循环与非法系统调用。

### 快速启动（板块二）
- **Windows 一键安装并启动**（需要 Python 3.11+）：
  进入 `ai-tank-arena/` 目录，双击 **`setup_and_run.bat`**（首次运行会自动创建本地 `.venv` 并安装依赖，随后自动打开浏览器访问 `http://127.0.0.1:8765`）。
- **命令行启动**：
  ```bash
  cd ai-tank-arena
  python -m venv .venv
  .venv\Scripts\activate      # Linux/macOS: source .venv/bin/activate
  pip install -r requirements.txt
  python main.py
  ```
  浏览器打开 `http://127.0.0.1:8765`。
- **运行自动化验收测试**：
  ```bash
  python tests/test_phase1.py
  python tests/test_phase2.py
  python tests/test_phase3.py
  python tests/test_live_mouse.py
  ```

---

## 密钥安全（BYOK）
- 所有 API Key 均由用户在本机运行时自行填写，保存在本地 `ai_config.json`（塔防）、浏览器 `localStorage` 或本地 `ai-tank-arena/.env`（坦克擂台）。
- 上述敏感文件及运行期缓存均已写入 `.gitignore`，**切勿将个人 API Key 提交到公开仓库**。

## 开源协议
本项目采用 [MIT License](LICENSE) 开源。
