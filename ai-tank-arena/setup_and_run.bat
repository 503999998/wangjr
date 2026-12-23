@echo off
chcp 65001 >nul
cd /d "%~dp0"

if not exist ".venv\Scripts\python.exe" (
    echo [1/2] 首次运行：正在创建本地虚拟环境 .venv 并安装依赖...
    py -3 -m venv .venv 2>nul || python -m venv .venv
    if not exist ".venv\Scripts\python.exe" (
        echo [错误] 未检测到 Python 3.11+，请先安装 Python 并勾选 Add to PATH。
        pause
        exit /b 1
    )
    ".venv\Scripts\python.exe" -m pip install --no-cache-dir -r requirements.txt
    if errorlevel 1 (
        echo [错误] 依赖安装失败，请检查网络或代理设置后重试。
        pause
        exit /b 1
    )
)

echo [2/2] 启动 AI 坦克动荡脚本擂台：http://127.0.0.1:8765
start "" "http://127.0.0.1:8765"
".venv\Scripts\python.exe" main.py
pause
