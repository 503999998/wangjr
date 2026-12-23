@echo off
chcp 65001 >nul
cd /d "%~dp0"
if not exist ".venv\Scripts\python.exe" (
    call setup_and_run.bat
    exit /b %errorlevel%
)
echo 启动 AI 坦克动荡脚本擂台：http://127.0.0.1:8765
start "" "http://127.0.0.1:8765"
".venv\Scripts\python.exe" main.py
pause
