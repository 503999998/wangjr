"""Windows 兼容的隔离脚本执行沙盒（基于子进程 + 管道 + 墙钟超时，不使用 signal.SIGALRM）。"""

from __future__ import annotations

import json
import os
import queue
import subprocess
import sys
import threading
import time
from pathlib import Path
from typing import Any

# 允许参赛脚本导入的纯算法/数学标准库白名单
ALLOWED_MODULES: frozenset[str] = frozenset({
    "math",
    "random",
    "collections",
    "heapq",
    "itertools",
    "functools",
    "bisect",
    "statistics",
    "typing",
    "dataclasses",
    "enum",
    "copy",
    "json",
    "re",
    "array",
    "operator",
})

# 子进程入口代码：在最小化安全 builtins 环境下加载选手脚本并通过 stdio JSON 逐帧响应
_SUBPROCESS_HARNESS: str = r"""
import builtins
import json
import sys

ALLOWED = {
    "math", "random", "collections", "heapq", "itertools",
    "functools", "bisect", "statistics", "typing", "dataclasses",
    "enum", "copy", "json", "re", "array", "operator",
}

def _safe_import(name, globals=None, locals=None, fromlist=(), level=0):
    root = name.split(".", 1)[0]
    if level != 0 or root not in ALLOWED:
        raise ImportError(f"禁止导入模块: {name}")
    return builtins.__import__(name, globals, locals, fromlist, level)

SAFE_BUILTINS = {
    "__import__": _safe_import,
    "abs": abs, "all": all, "any": any, "bin": bin, "bool": bool,
    "bytearray": bytearray, "bytes": bytes, "callable": callable,
    "chr": chr, "complex": complex, "dict": dict, "divmod": divmod,
    "enumerate": enumerate, "filter": filter, "float": float,
    "format": format, "frozenset": frozenset, "hash": hash, "hex": hex,
    "int": int, "isinstance": isinstance, "issubclass": issubclass,
    "iter": iter, "len": len, "list": list, "map": map, "max": max,
    "min": min, "next": next, "oct": oct, "ord": ord, "pow": pow,
    "range": range, "repr": repr, "reversed": reversed, "round": round,
    "set": set, "slice": slice, "sorted": sorted, "str": str,
    "sum": sum, "tuple": tuple, "zip": zip,
    "Exception": Exception, "ValueError": ValueError, "TypeError": TypeError,
    "KeyError": KeyError, "IndexError": IndexError, "ZeroDivisionError": ZeroDivisionError,
    "RuntimeError": RuntimeError, "StopIteration": StopIteration,
    "__build_class__": builtins.__build_class__,
    "__name__": "__bot__",
}

def main():
    init_line = sys.stdin.readline()
    if not init_line:
        return
    try:
        payload = json.loads(init_line)
        code = payload["code"]
        env = {"__builtins__": SAFE_BUILTINS, "__name__": "__bot__"}
        exec(compile(code, "<bot>", "exec"), env, env)
        decide_fn = env.get("decide")
        if not callable(decide_fn):
            sys.stdout.write(json.dumps({"ok": False, "error": "未定义可调用函数 decide(state)"}) + "\n")
            sys.stdout.flush()
            return
        sys.stdout.write(json.dumps({"ok": True}) + "\n")
        sys.stdout.flush()
    except Exception as exc:
        sys.stdout.write(json.dumps({"ok": False, "error": f"{type(exc).__name__}: {exc}"}) + "\n")
        sys.stdout.flush()
        return

    for line in sys.stdin:
        if not line:
            break
        line = line.strip()
        if not line:
            continue
        try:
            state = json.loads(line)
            act = decide_fn(state)
            if not isinstance(act, dict):
                sys.stdout.write(json.dumps({"ok": False, "error": f"decide 返回类型错误: {type(act).__name__}"}) + "\n")
            else:
                # 仅序列化必需的动作字段，容错缺失键
                out_act = {
                    "move": act.get("move", 0),
                    "turn": act.get("turn", 0),
                    "fire": act.get("fire", False),
                }
                sys.stdout.write(json.dumps({"ok": True, "action": out_act}) + "\n")
        except Exception as exc:
            sys.stdout.write(json.dumps({"ok": False, "error": f"{type(exc).__name__}: {exc}"}) + "\n")
        sys.stdout.flush()

if __name__ == "__main__":
    main()
"""


def run_sandbox_worker_stdio() -> None:
    """在打包后的冻结 .exe 中作为独立沙盒子进程入口运行（通过 --sandbox-worker 触发）。"""
    import builtins as _builtins

    def _safe_import(name: str, globals: Any = None, locals: Any = None, fromlist: Any = (), level: int = 0) -> Any:
        root = name.split(".", 1)[0]
        if level != 0 or root not in ALLOWED_MODULES:
            raise ImportError(f"禁止导入模块: {name}")
        return _builtins.__import__(name, globals, locals, fromlist, level)

    safe_builtins: dict[str, Any] = {
        "__import__": _safe_import,
        "abs": abs, "all": all, "any": any, "bin": bin, "bool": bool,
        "bytearray": bytearray, "bytes": bytes, "callable": callable,
        "chr": chr, "complex": complex, "dict": dict, "divmod": divmod,
        "enumerate": enumerate, "filter": filter, "float": float,
        "format": format, "frozenset": frozenset, "hash": hash, "hex": hex,
        "int": int, "isinstance": isinstance, "issubclass": issubclass,
        "iter": iter, "len": len, "list": list, "map": map, "max": max,
        "min": min, "next": next, "oct": oct, "ord": ord, "pow": pow,
        "range": range, "repr": repr, "reversed": reversed, "round": round,
        "set": set, "slice": slice, "sorted": sorted, "str": str,
        "sum": sum, "tuple": tuple, "zip": zip,
        "Exception": Exception, "ValueError": ValueError, "TypeError": TypeError,
        "KeyError": KeyError, "IndexError": IndexError, "ZeroDivisionError": ZeroDivisionError,
        "RuntimeError": RuntimeError, "StopIteration": StopIteration,
        "__build_class__": _builtins.__build_class__,
        "__name__": "__bot__",
    }

    try:
        sys.stdin.reconfigure(encoding="utf-8", errors="replace")
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass

    init_line = sys.stdin.readline()
    if not init_line:
        return
    try:
        payload = json.loads(init_line)
        code = payload["code"]
        env: dict[str, Any] = {"__builtins__": safe_builtins, "__name__": "__bot__"}
        exec(compile(code, "<bot>", "exec"), env, env)
        decide_fn = env.get("decide")
        if not callable(decide_fn):
            sys.stdout.write(json.dumps({"ok": False, "error": "未定义可调用函数 decide(state)"}) + "\n")
            sys.stdout.flush()
            return
        sys.stdout.write(json.dumps({"ok": True}) + "\n")
        sys.stdout.flush()
    except Exception as exc:
        sys.stdout.write(json.dumps({"ok": False, "error": f"{type(exc).__name__}: {exc}"}) + "\n")
        sys.stdout.flush()
        return

    for line in sys.stdin:
        if not line:
            break
        s = line.strip()
        if not s:
            continue
        try:
            state = json.loads(s)
            act = decide_fn(state)
            if not isinstance(act, dict):
                sys.stdout.write(json.dumps({"ok": False, "error": f"decide 返回类型错误: {type(act).__name__}"}) + "\n")
            else:
                out_act = {
                    "move": act.get("move", 0),
                    "turn": act.get("turn", 0),
                    "fire": act.get("fire", False),
                }
                sys.stdout.write(json.dumps({"ok": True, "action": out_act}) + "\n")
        except Exception as exc:
            sys.stdout.write(json.dumps({"ok": False, "error": f"{type(exc).__name__}: {exc}"}) + "\n")
        sys.stdout.flush()


class IsolatedBotWorker:
    """管理单个参赛脚本的独立隔离子进程，提供精确的墙钟单步超时保护。"""

    def __init__(
        self,
        bot_id: str,
        code: str,
        step_timeout_ms: float = 18.0,
        startup_timeout_sec: float = 3.0,
        max_restarts: int = 2,
    ) -> None:
        self.bot_id = bot_id
        self.code = code
        self.step_timeout_sec = max(0.005, step_timeout_ms / 1000.0)
        self.startup_timeout_sec = startup_timeout_sec
        self.max_restarts = max_restarts

        self._proc: subprocess.Popen[str] | None = None
        self._out_q: queue.Queue[str | None] = queue.Queue()
        self._reader_thread: threading.Thread | None = None
        self._restarts: int = 0
        self._dead_permanently: bool = False
        self.last_error: str | None = None

    def start(self) -> tuple[bool, str | None]:
        """启动子进程并加载选手脚本，返回 (是否成功, 错误信息)。"""
        self.close()
        self._out_q = queue.Queue()

        creation_flags = 0
        if os.name == "nt" and hasattr(subprocess, "CREATE_NO_WINDOW"):
            creation_flags = subprocess.CREATE_NO_WINDOW

        cmd = (
            [sys.executable, "--sandbox-worker"]
            if getattr(sys, "frozen", False)
            else [sys.executable, "-I", "-X", "utf8", "-u", "-c", _SUBPROCESS_HARNESS]
        )
        try:
            self._proc = subprocess.Popen(
                cmd,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                encoding="utf-8",
                errors="replace",
                bufsize=1,
                creationflags=creation_flags,
            )
        except Exception as exc:
            self.last_error = f"启动沙盒进程失败: {exc}"
            self._dead_permanently = True
            return (False, self.last_error)

        self._reader_thread = threading.Thread(
            target=self._read_stdout_loop,
            args=(self._proc, self._out_q),
            daemon=True,
        )
        self._reader_thread.start()

        assert self._proc.stdin is not None
        try:
            self._proc.stdin.write(json.dumps({"code": self.code}, ensure_ascii=True) + "\n")
            self._proc.stdin.flush()
        except Exception as exc:
            self.last_error = f"写入脚本到沙盒失败: {exc}"
            self.close()
            return (False, self.last_error)

        try:
            resp_line = self._out_q.get(timeout=self.startup_timeout_sec)
        except queue.Empty:
            self.last_error = f"脚本顶层加载超时 (>{self.startup_timeout_sec:.1f}s，可能存在顶层死循环)"
            self.close()
            self._dead_permanently = True
            return (False, self.last_error)

        if resp_line is None:
            self.last_error = "沙盒进程异常退出"
            self.close()
            self._dead_permanently = True
            return (False, self.last_error)

        try:
            resp = json.loads(resp_line)
        except json.JSONDecodeError:
            self.last_error = f"沙盒返回非 JSON 响应: {resp_line[:120]}"
            self.close()
            self._dead_permanently = True
            return (False, self.last_error)

        if not resp.get("ok", False):
            self.last_error = str(resp.get("error", "脚本初始化失败"))
            self.close()
            self._dead_permanently = True
            return (False, self.last_error)

        self.last_error = None
        return (True, None)

    @staticmethod
    def _read_stdout_loop(
        proc: subprocess.Popen[str], out_q: queue.Queue[str | None]
    ) -> None:
        assert proc.stdout is not None
        try:
            for line in proc.stdout:
                out_q.put(line)
        except Exception:
            pass
        finally:
            out_q.put(None)

    def step(
        self, state: dict[str, Any], timeout_override_ms: float | None = None
    ) -> tuple[dict[str, Any], str]:
        """
        执行单帧 decide(state)。
        返回 (action_dict, status_flag)，status_flag 为 "ok" | "timeout" | "error"。
        """
        idle = {"move": 0, "turn": 0, "fire": False}
        if self._dead_permanently:
            return (idle, "timeout" if (self.last_error and "超时" in self.last_error) else "error")

        if self._proc is None or self._proc.poll() is not None:
            if self._restarts >= self.max_restarts:
                self._dead_permanently = True
                return (idle, "timeout")
            self._restarts += 1
            ok, _ = self.start()
            if not ok:
                return (idle, "error")

        assert self._proc is not None and self._proc.stdin is not None
        try:
            self._proc.stdin.write(json.dumps(state, separators=(",", ":")) + "\n")
            self._proc.stdin.flush()
        except Exception as exc:
            self.last_error = f"发送状态失败: {exc}"
            self.close()
            return (idle, "error")

        wait_sec = (
            max(0.005, timeout_override_ms / 1000.0)
            if timeout_override_ms is not None
            else self.step_timeout_sec
        )
        try:
            resp_line = self._out_q.get(timeout=wait_sec)
        except queue.Empty:
            # 单帧超时：立即强杀卡死子进程，绝不阻塞主模拟循环
            self.last_error = f"单帧执行超时 (>{wait_sec * 1000.0:.0f}ms)"
            self.close()
            if self._restarts >= self.max_restarts:
                self._dead_permanently = True
            return (idle, "timeout")

        if resp_line is None:
            self.last_error = "沙盒进程中断"
            self.close()
            return (idle, "error")

        try:
            resp = json.loads(resp_line)
        except json.JSONDecodeError:
            self.last_error = "沙盒返回损坏"
            return (idle, "error")

        if not resp.get("ok", False):
            self.last_error = str(resp.get("error", "运行时异常"))
            return (idle, "error")

        return (resp["action"], "ok")

    def send_state(self, state: dict[str, Any]) -> bool:
        """非阻塞写入单帧状态（供 BotWorkerPool 并行流水线调用）。"""
        if self._dead_permanently:
            return False
        if self._proc is None or self._proc.poll() is not None:
            if self._restarts >= self.max_restarts:
                self._dead_permanently = True
                return False
            self._restarts += 1
            ok, _ = self.start()
            if not ok:
                return False
        assert self._proc is not None and self._proc.stdin is not None
        try:
            self._proc.stdin.write(json.dumps(state, separators=(",", ":")) + "\n")
            self._proc.stdin.flush()
            return True
        except Exception as exc:
            self.last_error = f"发送状态失败: {exc}"
            self.close()
            return False

    def recv_action(self, wait_sec: float) -> tuple[dict[str, Any], str]:
        """在指定剩余墙钟时间内读取该 bot 本帧响应。"""
        idle = {"move": 0, "turn": 0, "fire": False}
        if self._dead_permanently:
            return (idle, "timeout" if (self.last_error and "超时" in self.last_error) else "error")
        try:
            resp_line = self._out_q.get(timeout=max(0.001, wait_sec))
        except queue.Empty:
            self.last_error = f"单帧执行超时 (>{self.step_timeout_sec * 1000.0:.0f}ms)"
            self.close()
            if self._restarts >= self.max_restarts:
                self._dead_permanently = True
            return (idle, "timeout")
        if resp_line is None:
            self.last_error = "沙盒进程中断"
            self.close()
            return (idle, "error")
        try:
            resp = json.loads(resp_line)
        except json.JSONDecodeError:
            self.last_error = "沙盒返回损坏"
            return (idle, "error")
        if not resp.get("ok", False):
            self.last_error = str(resp.get("error", "运行时异常"))
            return (idle, "error")
        return (resp["action"], "ok")

    def close(self) -> None:
        if self._proc is not None:
            try:
                if self._proc.poll() is None:
                    self._proc.kill()
                    self._proc.wait(timeout=1.0)
            except Exception:
                pass
            for stream in (self._proc.stdin, self._proc.stdout, self._proc.stderr):
                if stream is not None:
                    try:
                        stream.close()
                    except Exception:
                        pass
            self._proc = None


class BotWorkerPool:
    """批量管理一场比赛中所有参赛脚本的隔离沙盒进程（支持单帧并行流水线）。"""

    def __init__(self, scripts: dict[str, str], step_timeout_ms: float = 18.0) -> None:
        self.scripts = scripts
        self.step_timeout_ms = step_timeout_ms
        self.workers: dict[str, IsolatedBotWorker] = {}

    def __enter__(self) -> BotWorkerPool:
        for bot_id, code in self.scripts.items():
            w = IsolatedBotWorker(bot_id, code, step_timeout_ms=self.step_timeout_ms)
            w.start()
            self.workers[bot_id] = w
        return self

    def step_bot(self, bot_id: str, state: dict[str, Any]) -> tuple[dict[str, Any], str]:
        w = self.workers.get(bot_id)
        if w is None:
            return ({"move": 0, "turn": 0, "fire": False}, "error")
        return w.step(state)

    def step_all(self, states_by_id: dict[str, dict[str, Any]]) -> dict[str, tuple[dict[str, Any], str]]:
        """同一帧并发向所有存活 AI 子进程投递状态并并行回收动作，显著降低多人局总耗时。"""
        idle = {"move": 0, "turn": 0, "fire": False}
        results: dict[str, tuple[dict[str, Any], str]] = {}
        pending: list[tuple[str, IsolatedBotWorker]] = []

        # 1. 同时写入全部管道，触发多进程并行计算
        for bot_id, state in states_by_id.items():
            w = self.workers.get(bot_id)
            if w is None:
                results[bot_id] = (idle, "error")
                continue
            if w.send_state(state):
                pending.append((bot_id, w))
            else:
                flag = "timeout" if (w.last_error and "超时" in w.last_error) else "error"
                results[bot_id] = (idle, flag)

        # 2. 在共享墙钟截止时间内统一回收结果
        deadline = time.perf_counter() + max(0.008, self.step_timeout_ms / 1000.0)
        for bot_id, w in pending:
            rem = deadline - time.perf_counter()
            results[bot_id] = w.recv_action(rem if rem > 0.001 else 0.001)
        return results

    def __exit__(self, exc_type: Any, exc: Any, tb: Any) -> None:
        for w in self.workers.values():
            w.close()
        self.workers.clear()
