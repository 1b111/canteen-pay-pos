@echo off
rem Opens the School Vault POS preview (sample data only): the vendor's screen
rem and the student's screen, each in its own window.
rem Keep this black window open while you look; close it when you are done.
cd /d "%~dp0"
if not exist build\web\index.html (
  echo The preview has not been built yet. In this folder run:
  echo   flutter build web --release --no-web-resources-cdn --pwa-strategy=none
  pause
  exit /b 1
)
start "" http://localhost:8770
start "" http://localhost:8770/?screen=student
python tool\serve_preview.py 8770
