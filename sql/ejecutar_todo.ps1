<#
===============================================================================
Script:      ejecutar_todo.ps1
Proposito:   Ejecuta sql\ejecutar_todo.sql con sqlcmd sin editar ninguna ruta:
             detecta la carpeta del repositorio y la pasa como repo_root.
Uso:         powershell -ExecutionPolicy Bypass -File sql\ejecutar_todo.ps1
             powershell -ExecutionPolicy Bypass -File sql\ejecutar_todo.ps1 -Servidor "localhost\SQLEXPRESS"
Requisitos:  sqlcmd en el PATH y autenticacion integrada de Windows.
===============================================================================
#>
param(
    [string]$Servidor = "localhost"
)

$ErrorActionPreference = "Stop"
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$origen   = Join-Path $PSScriptRoot "ejecutar_todo.sql"
$temporal = Join-Path ([IO.Path]::GetTempPath()) "ejecutar_todo_DW_Dinamita.sql"

# Se reemplaza solo la linea :setvar repo_root por la ruta real del repositorio.
$contenido = Get-Content $origen -Encoding UTF8
$contenido = $contenido -replace '^:setvar repo_root .*', (':setvar repo_root "' + $repoRoot + '"')
[IO.File]::WriteAllLines($temporal, $contenido, (New-Object Text.UTF8Encoding $true))

Write-Host "Repositorio: $repoRoot"
Write-Host "Servidor:    $Servidor"
& sqlcmd -S $Servidor -E -C -f 65001 -b -i $temporal -W -s "|"
$codigo = $LASTEXITCODE
Remove-Item $temporal -ErrorAction SilentlyContinue
if ($codigo -ne 0) { Write-Error "La reconstruccion termino con errores (codigo $codigo)."; exit $codigo }
Write-Host "Reconstruccion completada."
