/*
===============================================================================
Script:      03_procs_control.sql
Propósito:   Procedimientos del esquema etl:
             - etl.registrar_log : escribe una fila en la bitácora ETL con sus
                                   cifras de control y calcula el estado
                                   (OK si filas leídas = cargadas + rechazadas
                                   y, cuando hay sumas, origen = destino).
             - etl.cargar_todo   : orquesta la carga completa Bronce -> Plata ->
                                   Oro como UNA ejecución identificada en
                                   etl.dwh_ejecucion (cada procedimiento de capa
                                   sigue siendo independiente y re-ejecutable).
Uso:         EXEC etl.cargar_todo @ruta_raw = N'C:\...\INF432_PF_Dinamita\data\raw';
Nota:        Los procedimientos de capa (bronze.*, silver.*, gold.*) se crean en
             scripts posteriores; SQL Server resuelve los nombres al ejecutar.
===============================================================================
*/
USE DW_Dinamita;
GO

CREATE OR ALTER PROCEDURE etl.registrar_log
    @capa             NVARCHAR(20),
    @proceso          NVARCHAR(100),
    @tabla_destino    NVARCHAR(100),
    @filas_leidas     INT,
    @filas_rechazadas INT,
    @filas_cargadas   INT,
    @suma_origen      DECIMAL(18, 2) = NULL,
    @suma_destino     DECIMAL(18, 2) = NULL,
    @inicio           DATETIME2
AS
BEGIN
    SET NOCOUNT ON;

    INSERT INTO etl.dwh_load_log (
        capa, proceso, tabla_destino, filas_leidas, filas_rechazadas,
        filas_cargadas, suma_origen, suma_destino, duracion_seg, estado
    )
    VALUES (
        @capa, @proceso, @tabla_destino, @filas_leidas, @filas_rechazadas,
        @filas_cargadas, @suma_origen, @suma_destino,
        DATEDIFF(SECOND, @inicio, SYSDATETIME()),
        CASE
            WHEN @filas_leidas <> @filas_cargadas + @filas_rechazadas THEN N'ALERTA'
            WHEN @suma_origen IS NOT NULL AND ISNULL(@suma_destino, -1) <> @suma_origen THEN N'ALERTA'
            ELSE N'OK'
        END
    );
END;
GO

CREATE OR ALTER PROCEDURE etl.cargar_todo
    @ruta_raw NVARCHAR(1000)
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @ejecucion_id INT;

    INSERT INTO etl.dwh_ejecucion (estado) VALUES (N'EN CURSO');
    SET @ejecucion_id = SCOPE_IDENTITY();

    -- Todas las filas de bitácora y de rechazos de esta sesión quedan
    -- asociadas a la ejecución (valor por defecto de la columna ejecucion_id).
    EXEC sys.sp_set_session_context @key = N'ejecucion_id', @value = @ejecucion_id;

    BEGIN TRY
        PRINT N'Ejecución ' + CAST(@ejecucion_id AS NVARCHAR(10)) + N': capa Bronce...';
        EXEC bronze.load_bronze    @ruta_raw = @ruta_raw;
        EXEC bronze.load_bronze_wb @ruta_raw = @ruta_raw;

        PRINT N'Ejecución ' + CAST(@ejecucion_id AS NVARCHAR(10)) + N': capa Plata...';
        EXEC silver.load_silver;
        EXEC silver.load_silver_wb;

        PRINT N'Ejecución ' + CAST(@ejecucion_id AS NVARCHAR(10)) + N': capa Oro...';
        EXEC gold.load_gold;

        UPDATE etl.dwh_ejecucion
        SET fecha_fin = SYSDATETIME(),
            estado    = CASE WHEN EXISTS (SELECT 1 FROM etl.dwh_load_log
                                          WHERE ejecucion_id = @ejecucion_id AND estado <> N'OK')
                             THEN N'ALERTA' ELSE N'OK' END
        WHERE ejecucion_id = @ejecucion_id;
    END TRY
    BEGIN CATCH
        UPDATE etl.dwh_ejecucion
        SET fecha_fin = SYSDATETIME(), estado = N'ERROR', mensaje_error = ERROR_MESSAGE()
        WHERE ejecucion_id = @ejecucion_id;

        EXEC sys.sp_set_session_context @key = N'ejecucion_id', @value = NULL;
        THROW;
    END CATCH;

    EXEC sys.sp_set_session_context @key = N'ejecucion_id', @value = NULL;

    -- Resumen de la ejecución
    SELECT ejecucion_id, fecha_inicio, fecha_fin, duracion_seg, estado
    FROM etl.dwh_ejecucion
    WHERE ejecucion_id = @ejecucion_id;
END;
GO
