USE DW_Dinamita;
GO

CREATE OR ALTER PROCEDURE bronze.load_bronze
    @ruta_raw NVARCHAR(2000)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF NULLIF(TRIM(@ruta_raw), N'') IS NULL
        THROW 50001, N'Indicá la carpeta que contiene los tres CSV.', 1;

    SET @ruta_raw = TRIM(@ruta_raw);

    IF RIGHT(@ruta_raw, 1) <> N'\'
        SET @ruta_raw = @ruta_raw + N'\';

    DECLARE @archivos TABLE (
        orden   INT PRIMARY KEY,
        tabla   SYSNAME,
        archivo NVARCHAR(100)
    );

    INSERT INTO @archivos (orden, tabla, archivo)
    VALUES
        (1, N'gs_orders',  N'orders.csv'),
        (2, N'gs_returns', N'returns.csv'),
        (3, N'gs_people',  N'people.csv');

    DECLARE @orden INT = 1,
            @tabla SYSNAME,
            @archivo NVARCHAR(100),
            @ruta_archivo NVARCHAR(2200),
            @sql NVARCHAR(MAX),
            @filas INT,
            @inicio DATETIME2;

    BEGIN TRY
        BEGIN TRANSACTION;

        WHILE @orden <= 3
        BEGIN
            SELECT @tabla = tabla, @archivo = archivo
            FROM @archivos
            WHERE orden = @orden;

            SET @ruta_archivo = @ruta_raw + @archivo;
            SET @inicio = SYSDATETIME();

            SET @sql = N'
                TRUNCATE TABLE bronze.' + QUOTENAME(@tabla) + N';

                BULK INSERT bronze.' + QUOTENAME(@tabla) + N'
                FROM ''' + REPLACE(@ruta_archivo, N'''', N'''''') + N'''
                WITH (
                    FORMAT = ''CSV'',
                    FIRSTROW = 2,
                    FIELDTERMINATOR = '','',
                    FIELDQUOTE = ''"'',
                    CODEPAGE = ''65001'',
                    MAXERRORS = 0
                );

                SET @cantidad = @@ROWCOUNT;';

            EXEC sys.sp_executesql
                @sql,
                N'@cantidad INT OUTPUT',
                @cantidad = @filas OUTPUT;

            INSERT INTO etl.dwh_load_log (
                capa, proceso, tabla_destino,
                filas_leidas, filas_rechazadas, filas_cargadas,
                duracion_seg, estado
            )
            VALUES (
                N'Bronce', N'bronze.load_bronze', N'bronze.' + @tabla,
                @filas, 0, @filas,
                DATEDIFF(SECOND, @inicio, SYSDATETIME()), N'OK'
            );

            SET @orden += 1;
        END;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;

        THROW;
    END CATCH;
END;
GO