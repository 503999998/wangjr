"""参赛脚本清洗、AST 安全检查与 10 帧子进程空跑校验管道。"""

from __future__ import annotations

import ast
import re
import time
from typing import Any

from engine.map_gen import generate_map
from engine.physics import PhysicsWorld, TankState
from sandbox.worker import ALLOWED_MODULES, IsolatedBotWorker

# 禁止调用的危险内建函数
BANNED_CALLS: frozenset[str] = frozenset({
    "eval",
    "exec",
    "compile",
    "open",
    "__import__",
    "globals",
    "locals",
    "vars",
    "dir",
    "getattr",
    "setattr",
    "delattr",
    "breakpoint",
    "input",
    "memoryview",
    "help",
})

# 明确禁用的高危模块黑名单（作为白名单外的清晰错误提示）
EXPLICIT_BANNED_MODULES: frozenset[str] = frozenset({
    "os", "sys", "subprocess", "socket", "shutil", "pathlib",
    "ctypes", "importlib", "builtins", "urllib", "http", "requests",
    "httpx", "threading", "multiprocessing", "signal", "inspect",
    "pickle", "marshal", "gc", "winreg", "pty", "fcntl",
})

_FENCE_RE = re.compile(r"```(?:python|py)?\s*\r?\n(.*?)```", re.DOTALL | re.IGNORECASE)
_OPEN_FENCE_RE = re.compile(r"```(?:python|py)?\s*\r?\n", re.IGNORECASE)


def extract_python_code(raw_text: str) -> tuple[str, bool]:
    """
    剥离 Markdown 代码围栏，提取完整 Python 脚本。
    返回 (extracted_code, has_unclosed_fence)。
    """
    text = raw_text.strip()
    if not text:
        return ("", False)

    matches = _FENCE_RE.findall(text)
    if matches:
        # 优先取包含 def decide 的代码块，否则取第一个代码块
        for block in matches:
            if "def decide" in block:
                return (block.strip(), False)
        return (matches[0].strip(), False)

    # 若检测到未闭合的代码围栏，标记为 unclosed（供 Phase 3 区分 TLE 未交卷）
    if _OPEN_FENCE_RE.search(text):
        return ("", True)

    return (text, False)


def check_ast_safety(code: str) -> list[str]:
    """执行语法解析、函数契约检查与 AST 安全白名单校验，返回违规错误列表。"""
    errors: list[str] = []
    if not code.strip():
        return ["脚本内容为空"]

    try:
        tree = ast.parse(code, filename="<bot>")
    except SyntaxError as exc:
        return [f"语法错误 (第 {exc.lineno} 行): {exc.msg}"]

    # 1. 检查是否定义顶层 def decide(state)
    decide_node: ast.FunctionDef | None = None
    for node in tree.body:
        if isinstance(node, ast.FunctionDef) and node.name == "decide":
            decide_node = node
            break
    if decide_node is None:
        errors.append("缺少必需的顶层函数 def decide(state):")
    else:
        pos_args = len(decide_node.args.args) + len(decide_node.args.posonlyargs)
        has_vararg = decide_node.args.vararg is not None
        if pos_args < 1 and not has_vararg:
            errors.append("decide 函数必须至少接收 1 个参数 state，如 def decide(state):")

    # 2. 遍历整棵 AST 检查危险导入、危险调用、双下划线逃逸
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            for alias in node.names:
                root = alias.name.split(".", 1)[0]
                if root not in ALLOWED_MODULES:
                    errors.append(f"禁止导入模块 '{alias.name}'（仅允许纯数学/数据结构标准库）")
        elif isinstance(node, ast.ImportFrom):
            if node.level and node.level > 0:
                errors.append("禁止使用相对导入")
            elif node.module:
                root = node.module.split(".", 1)[0]
                if root not in ALLOWED_MODULES:
                    errors.append(f"禁止从模块 '{node.module}' 导入（仅允许纯数学/数据结构标准库）")
        elif isinstance(node, ast.Call):
            if isinstance(node.func, ast.Name) and node.func.id in BANNED_CALLS:
                errors.append(f"禁止调用危险函数 '{node.func.id}()'")
        elif isinstance(node, ast.Name):
            if node.id in BANNED_CALLS:
                errors.append(f"禁止引用危险内建 '{node.id}'")
            elif node.id.startswith("__") and node.id.endswith("__"):
                errors.append(f"禁止访问双下划线魔术名称 '{node.id}'")
        elif isinstance(node, ast.Attribute):
            if node.attr.startswith("__") and node.attr.endswith("__"):
                errors.append(f"禁止访问双下划线属性 '.{node.attr}'")

    return errors


def validate_bot_code(
    raw_text: str,
    sample_map: dict[str, Any] | None = None,
    dry_run_frames: int = 10,
    step_timeout_ms: float = 20.0,
) -> dict[str, Any]:
    """
    统一校验管道：剥离围栏 -> AST 安全与契约检查 -> 子进程隔离空跑 10 帧。
    返回字典：
    {
        "ok": bool,
        "error_type": None | "SYN" | "TLE",
        "error": str | None,
        "cleaned_code": str,
        "avg_ms": float,
    }
    """
    code, unclosed = extract_python_code(raw_text)
    if unclosed:
        return {
            "ok": False,
            "error_type": "TLE",
            "error": "代码块未闭合（疑似生成中断或超时未交卷）",
            "cleaned_code": "",
            "avg_ms": 0.0,
        }

    ast_errors = check_ast_safety(code)
    if ast_errors:
        return {
            "ok": False,
            "error_type": "SYN",
            "error": "；".join(ast_errors[:4]),
            "cleaned_code": code,
            "avg_ms": 0.0,
        }

    # 构建轻量测试世界进行 10 帧真实 state 隔离空跑
    test_map = sample_map if sample_map is not None else generate_map(
        cols=10, rows=8, num_tanks=2, seed=424242
    )
    sp0 = test_map["spawns"][0]
    sp1 = test_map["spawns"][1]
    tanks = [
        TankState(id="tank_1", display_name="TestBot", x=float(sp0["x"]), y=float(sp0["y"]), angle=float(sp0["angle"])),
        TankState(id="tank_2", display_name="Dummy", x=float(sp1["x"]), y=float(sp1["y"]), angle=float(sp1["angle"])),
    ]
    world = PhysicsWorld(test_map, tanks)

    worker = IsolatedBotWorker(
        "validator_bot",
        code,
        step_timeout_ms=step_timeout_ms,
        startup_timeout_sec=2.0,
        max_restarts=0,
    )
    try:
        started, start_err = worker.start()
        if not started:
            is_tle = bool(start_err and "超时" in start_err)
            return {
                "ok": False,
                "error_type": "TLE" if is_tle else "SYN",
                "error": start_err or "脚本加载失败",
                "cleaned_code": code,
                "avg_ms": 0.0,
            }

        total_ms = 0.0
        for frame_i in range(dry_run_frames):
            st = world.build_state_for("tank_1")
            # 首帧允许略宽的冷启动余量，其余帧严格按单帧超时校验
            t_limit = max(60.0, step_timeout_ms * 2.5) if frame_i == 0 else step_timeout_ms
            t0 = time.perf_counter()
            act, flag = worker.step(st, timeout_override_ms=t_limit)
            total_ms += (time.perf_counter() - t0) * 1000.0
            if flag == "timeout":
                return {
                    "ok": False,
                    "error_type": "TLE",
                    "error": f"空跑第 {frame_i + 1} 帧超时（>{t_limit:.0f}ms，请避免死循环或过重计算）",
                    "cleaned_code": code,
                    "avg_ms": round(total_ms / float(frame_i + 1), 2),
                }
            if flag != "ok":
                return {
                    "ok": False,
                    "error_type": "SYN",
                    "error": f"空跑第 {frame_i + 1} 帧运行出错: {worker.last_error}",
                    "cleaned_code": code,
                    "avg_ms": round(total_ms / float(frame_i + 1), 2),
                }
            world.step({"tank_1": act, "tank_2": {"move": 0, "turn": 0, "fire": False}})

        return {
            "ok": True,
            "error_type": None,
            "error": None,
            "cleaned_code": code,
            "avg_ms": round(total_ms / float(max(1, dry_run_frames)), 2),
        }
    finally:
        worker.close()
