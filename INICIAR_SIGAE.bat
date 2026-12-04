@echo off
title SIGAE
echo ============================================================
echo  SIGAE - Sistema de Gestion de Actividades Extra-Escolares
echo  Corre la aplicacion web en esta computadora y la conecta
echo  al servidor publicado. No necesita el archivo .env.
echo ============================================================
echo.
cd /d "%~dp0frontend"

where node >nul 2>nul
if errorlevel 1 goto sin_node
node -e "process.exit(Number(process.versions.node.split('.')[0]) >= 20 ? 0 : 1)"
if errorlevel 1 goto node_viejo

if exist node_modules goto arrancar
echo Instalando dependencias del frontend. Solo pasa la primera vez y necesita internet...
call npm install
if errorlevel 1 goto fallo_npm

:arrancar
set API_DESTINO=https://sigae-zenit-backend.vercel.app
echo.
echo Abriendo SIGAE en http://localhost:5173
echo Para detenerlo, cierra esta ventana.
echo.
call npm run dev -- --open
pause
exit /b 0

:sin_node
echo [ERROR] No se encontro Node.js.
echo Instala la version LTS desde https://nodejs.org y vuelve a abrir este archivo.
pause
exit /b 1

:node_viejo
echo [ERROR] Se necesita Node.js 20 o mas nuevo. Instala la version LTS desde https://nodejs.org
pause
exit /b 1

:fallo_npm
echo [ERROR] No se pudieron instalar las dependencias. Revisa tu conexion a internet.
pause
exit /b 1
