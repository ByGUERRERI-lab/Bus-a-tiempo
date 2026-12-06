@echo off
REM Compila la version web y la publica en Cloudflare (servidor incluido).
cd /d "%~dp0"

REM Si Flutter no esta en el PATH, lo buscamos en las carpetas habituales.
where flutter >nul 2>nul
if errorlevel 1 (
  if exist "C:\dev\flutter\bin\flutter.bat" set "PATH=C:\dev\flutter\bin;%PATH%"
  if exist "C:\flutter\bin\flutter.bat" set "PATH=C:\flutter\bin;%PATH%"
  if exist "C:\src\flutter\bin\flutter.bat" set "PATH=C:\src\flutter\bin;%PATH%"
  if exist "%USERPROFILE%\flutter\bin\flutter.bat" set "PATH=%USERPROFILE%\flutter\bin;%PATH%"
)
where flutter >nul 2>nul
if errorlevel 1 (
  echo No encuentro Flutter. Ejecute este archivo desde la terminal de VS Code.
  goto error
)

REM Comprobamos que estamos en la carpeta del proyecto.
if not exist pubspec.yaml (
  echo Este archivo tiene que estar dentro de la carpeta mapabuses.
  goto error
)

echo.
echo === 0/3 Actualizando los horarios de Cercanias (Renfe) ===
node servidor\cercanias.js
if errorlevel 1 goto error

echo.
echo === 1/3 Compilando la version web ===
call flutter build web --release
if errorlevel 1 goto error

echo.
echo === 2/3 Comprobando que las claves de EMT no van dentro de la web ===
powershell -NoProfile -ExecutionPolicy Bypass -File servidor\comprobar_claves.ps1
if errorlevel 1 goto error

echo.
echo === 3/3 Publicando en Cloudflare ===
cd servidor
if not exist node_modules call npm install
call npx wrangler deploy
if errorlevel 1 goto error

echo.
echo Listo. Abra en el iPhone la direccion https://....workers.dev que aparece arriba.
pause
exit /b 0

:error
echo.
echo Ha habido un error. Copie el texto de arriba y paseselo a Claude.
pause
exit /b 1
