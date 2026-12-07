/*
===============================================================================
Script:      ejecutar_todo.sql
Propósito:   Reconstruye de cero la base de datos DW_Dinamita (Arquitectura
             Medallón completa: Bronce -> Plata -> Oro + vistas y diccionario)
             y ejecuta la carga completa con sus cifras de control.

Opción A - SSMS (Modo SQLCMD):
             1. Menú Consulta (Query) -> Modo SQLCMD (SQLCMD Mode).
             2. Ajustar únicamente la variable :setvar repo_root con la ruta
                local donde se clonó el repositorio (sin barra final).
             3. Ejecutar completo con F5.

Opción B - Consola (sin editar nada):
             powershell -ExecutionPolicy Bypass -File sql\ejecutar_todo.ps1
             (detecta la ruta del repositorio automáticamente).

Orden de ejecución:
             00 base, esquemas, tablas y procedimientos de control
             01 Bronce  (tablas + procedimientos de carga)
             02 Plata   (tablas + procedimientos de carga)
             03 Oro     (modelo dimensional + procedimiento de carga + vistas
                         + diccionario de datos)
             Carga completa: EXEC etl.cargar_todo (Bronce -> Plata -> Oro)
             Verificación de cifras de control y rechazos.
===============================================================================
*/

:on error exit
:setvar repo_root "D:\1.CARRERA UNIVERSITARIA\11. DECIMO SEGUNDO SEMESTRE\4.SOPORTE 2-2026\PROYECTO FINAL\PROYECTO\INF432_PF_Dinamita"

USE master;
GO

PRINT '===============================================================================';
PRINT 'INICIANDO RECONSTRUCCION COMPLETA DE DW_Dinamita';
PRINT 'Ruta del repositorio: $(repo_root)';
PRINT '===============================================================================';
GO

-- 1. Base de datos, esquemas, tablas y procedimientos de control ETL
PRINT '>> [1/6] Creando base de datos, esquemas y objetos de control...';
:r $(repo_root)\sql\00_base_y_esquemas\01_init_database.sql
:r $(repo_root)\sql\00_base_y_esquemas\02_tablas_control.sql
:r $(repo_root)\sql\00_base_y_esquemas\03_procs_control.sql
GO

-- 2. Capa Bronce: tablas y procedimientos (3 CSV Global Superstore + 1 JSON Banco Mundial)
PRINT '>> [2/6] Creando objetos de Capa Bronce...';
:r $(repo_root)\sql\01_bronze\01_tablas_bronze.sql
:r $(repo_root)\sql\01_bronze\02_load_bronze.sql
:r $(repo_root)\sql\01_bronze\03_wb_countries_bronze.sql
GO

-- 3. Capa Plata: tablas y procedimientos
PRINT '>> [3/6] Creando objetos de Capa Plata...';
:r $(repo_root)\sql\02_silver\01_tablas_silver.sql
:r $(repo_root)\sql\02_silver\02_load_silver.sql
:r $(repo_root)\sql\02_silver\04_wb_countries_silver.sql
GO

-- 4. Capa Oro: modelo dimensional (14 dimensiones + 9 hechos), procedimiento,
--    vistas para minería y diccionario de datos
PRINT '>> [4/6] Creando objetos de Capa Oro, vistas y diccionario de datos...';
:r $(repo_root)\sql\03_gold\01_tablas_gold.sql
:r $(repo_root)\sql\03_gold\02_proc_load_gold.sql
:r $(repo_root)\sql\03_gold\03_vistas_mineria.sql
:r $(repo_root)\sql\03_gold\04_diccionario_datos.sql
GO

-- 5. Carga completa del pipeline ETL (Bronce -> Plata -> Oro) como una ejecución
PRINT '>> [5/6] Ejecutando carga completa: Bronce -> Plata -> Oro...';
USE DW_Dinamita;
GO

EXEC etl.cargar_todo @ruta_raw = N'$(repo_root)\data\raw';
GO

-- 6. Verificación y conciliación de cifras de control
PRINT '>> [6/6] Validando cifras de control y rechazos...';
SELECT
    l.ejecucion_id, l.log_id, l.capa, l.proceso, l.tabla_destino,
    l.filas_leidas, l.filas_rechazadas, l.filas_cargadas,
    l.suma_origen, l.suma_destino, l.diferencia, l.duracion_seg, l.estado
FROM etl.dwh_load_log l
WHERE l.ejecucion_id = (SELECT MAX(ejecucion_id) FROM etl.dwh_ejecucion)
ORDER BY l.log_id;

SELECT capa, tabla_origen, regla_incumplida, COUNT(*) AS filas_rechazadas
FROM etl.dwh_rejected_rows
WHERE ejecucion_id = (SELECT MAX(ejecucion_id) FROM etl.dwh_ejecucion)
GROUP BY capa, tabla_origen, regla_incumplida;

SELECT
    CASE WHEN COUNT(*) = 0 THEN N'CONCILIACION OK: todas las tablas cuadran'
         ELSE N'ATENCION: hay tablas con estado ALERTA' END AS resultado
FROM etl.dwh_load_log
WHERE ejecucion_id = (SELECT MAX(ejecucion_id) FROM etl.dwh_ejecucion)
  AND estado <> N'OK';
GO

PRINT '===============================================================================';
PRINT 'RECONSTRUCCION COMPLETADA. Siguiente paso: ejecutar los notebooks de mineria/';
PRINT '===============================================================================';
GO
