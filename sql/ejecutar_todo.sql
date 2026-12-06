/*
===============================================================================
Script:      ejecutar_todo.sql
Propósito:   Reconstruye de cero la base de datos DW_Dinamita (Arquitectura
             Medallón completa: Bronce -> Plata -> Oro + Vistas de Minería)
             y ejecuta la conciliación final de cifras de control.

Requisitos:  1. Activar el Modo SQLCMD en SSMS:
                Menú superior -> Consulta (Query) -> Modo SQLCMD (SQLCMD Mode)
             2. Ajustar únicamente la variable :setvar repo_root con la ruta
                local donde se clonó el repositorio.
             3. Ejecutar completo con F5.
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

-- 1. Base de datos, esquemas y tablas de control ETL
PRINT '>> [1/6] Creando base de datos, esquemas y tablas de control...';
:r $(repo_root)\sql\00_base_y_esquemas\01_init_database.sql
:r $(repo_root)\sql\00_base_y_esquemas\02_tablas_control.sql
GO

-- 2. Capa Bronce: DDL y procedimientos (3 CSV Global Superstore + 1 JSON Banco Mundial)
PRINT '>> [2/6] Creando objetos de Capa Bronce...';
:r $(repo_root)\sql\01_bronze\01_tablas_bronze.sql
:r $(repo_root)\sql\01_bronze\02_load_bronze.sql
:r $(repo_root)\sql\01_bronze\03_wb_countries_bronze.sql
GO

-- 3. Capa Plata: DDL y procedimientos
PRINT '>> [3/6] Creando objetos de Capa Plata...';
:r $(repo_root)\sql\02_silver\01_tablas_silver.sql
:r $(repo_root)\sql\02_silver\02_load_silver.sql
:r $(repo_root)\sql\02_silver\04_wb_countries_silver.sql
GO

-- 4. Capa Oro: Modelo dimensional (constelación: 4 dimensiones + 3 hechos), SP y vistas
PRINT '>> [4/6] Creando objetos de Capa Oro y vistas analíticas...';
:r $(repo_root)\sql\03_gold\01_tablas_gold.sql
:r $(repo_root)\sql\03_gold\02_proc_load_gold.sql
:r $(repo_root)\sql\03_gold\03_vistas_mineria.sql
GO

-- 5. Ejecución completa del pipeline ETL (Bronce -> Plata -> Oro)
PRINT '>> [5/6] Ejecutando cargas ETL: Bronce -> Plata -> Oro...';
USE DW_Dinamita;
GO

EXEC bronze.load_bronze    @ruta_raw = N'$(repo_root)\data\raw';
EXEC bronze.load_bronze_wb @ruta_raw = N'$(repo_root)\data\raw';
GO

EXEC silver.load_silver;
EXEC silver.load_silver_wb;
GO

EXEC gold.load_gold;
GO

-- 6. Verificación y conciliación final de cifras de control
PRINT '>> [6/6] Validando cifras de control y rechazos...';
SELECT
    log_id,
    capa,
    proceso,
    tabla_destino,
    filas_leidas,
    filas_rechazadas,
    filas_cargadas,
    suma_origen,
    suma_destino,
    diferencia,
    duracion_seg,
    estado
FROM etl.dwh_load_log
ORDER BY log_id;

SELECT
    capa,
    tabla_origen,
    regla_incumplida,
    COUNT(*) AS filas_rechazadas
FROM etl.dwh_rejected_rows
GROUP BY capa, tabla_origen, regla_incumplida;
GO

PRINT '===============================================================================';
PRINT 'RECONSTRUCCION COMPLETADA EXITOSAMENTE';
PRINT '===============================================================================';
GO