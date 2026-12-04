/*
===============================================================================
Script:      03_wb_countries_bronze.sql
Propósito:   Crea la tabla cruda bronze.wb_countries y el procedimiento
             bronze.load_bronze_wb para ingerir la 4ta fuente heterogénea
             (catálogo de países del Banco Mundial en formato JSON) sin
             transformaciones, registrando cifras de control en etl.dwh_load_log.
Fuente:      World Bank API v2 (https://api.worldbank.org/v2/country?format=json&per_page=400)
Uso:         EXEC bronze.load_bronze_wb @ruta_raw = N'...ruta...\data\raw';
===============================================================================
*/
USE DW_Dinamita;
GO

IF OBJECT_ID(N'bronze.wb_countries', N'U') IS NOT NULL
    DROP TABLE bronze.wb_countries;
GO

CREATE TABLE bronze.wb_countries (
    iso3_code        NVARCHAR(100) NULL,
    iso2_code        NVARCHAR(100) NULL,
    country_name     NVARCHAR(255) NULL,
    wb_region        NVARCHAR(255) NULL,
    wb_admin_region  NVARCHAR(255) NULL,
    income_level     NVARCHAR(255) NULL,
    lending_type     NVARCHAR(255) NULL,
    capital_city     NVARCHAR(255) NULL,
    longitude        NVARCHAR(100) NULL,
    latitude         NVARCHAR(100) NULL,
    dwh_create_date  DATETIME2     NOT NULL DEFAULT SYSDATETIME()
);
GO

CREATE OR ALTER PROCEDURE bronze.load_bronze_wb
    @ruta_raw NVARCHAR(1000)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE
        @t_inicio     DATETIME2 = SYSDATETIME(),
        @t_fin        DATETIME2,
        @ruta_limpia  NVARCHAR(1000),
        @archivo      NVARCHAR(1000),
        @sql          NVARCHAR(MAX),
        @json         NVARCHAR(MAX),
        @filas        INT;

    BEGIN TRY
        SET @ruta_limpia = CASE
            WHEN RIGHT(@ruta_raw, 1) IN (N'\', N'/') THEN LEFT(@ruta_raw, LEN(@ruta_raw) - 1)
            ELSE @ruta_raw
        END;

        SET @archivo = @ruta_limpia + N'\wb_countries.json';

        -- Lectura nativa del archivo JSON completo en texto crudo
        SET @sql = N'
            SELECT @json_out = BulkColumn
            FROM OPENROWSET(BULK ''' + REPLACE(@archivo, N'''', N'''''') + N''', SINGLE_CLOB) AS j;
        ';

        EXEC sp_executesql
            @sql,
            N'@json_out NVARCHAR(MAX) OUTPUT',
            @json_out = @json OUTPUT;

        IF ISJSON(@json) <> 1
            THROW 50001, 'El archivo wb_countries.json no contiene un JSON válido.', 1;

        BEGIN TRANSACTION;

        TRUNCATE TABLE bronze.wb_countries;

        -- En la API v2 del Banco Mundial, $[0] es metadata de paginación y $[1] el arreglo de países
        INSERT INTO bronze.wb_countries (
            iso3_code, iso2_code, country_name, wb_region, wb_admin_region,
            income_level, lending_type, capital_city, longitude, latitude
        )
        SELECT
            iso3_code, iso2_code, country_name, wb_region, wb_admin_region,
            income_level, lending_type, capital_city, longitude, latitude
        FROM OPENJSON(@json, N'$[1]')
        WITH (
            iso3_code        NVARCHAR(100) N'$.id',
            iso2_code        NVARCHAR(100) N'$.iso2Code',
            country_name     NVARCHAR(255) N'$.name',
            wb_region        NVARCHAR(255) N'$.region.value',
            wb_admin_region  NVARCHAR(255) N'$.adminregion.value',
            income_level     NVARCHAR(255) N'$.incomeLevel.value',
            lending_type     NVARCHAR(255) N'$.lendingType.value',
            capital_city     NVARCHAR(255) N'$.capitalCity',
            longitude        NVARCHAR(100) N'$.longitude',
            latitude         NVARCHAR(100) N'$.latitude'
        );

        SELECT @filas = COUNT(*) FROM bronze.wb_countries;
        SET @t_fin = SYSDATETIME();

        INSERT INTO etl.dwh_load_log (
            capa, proceso, tabla_destino, filas_leidas, filas_rechazadas,
            filas_cargadas, duracion_seg, estado
        )
        VALUES (
            N'BRONZE', N'bronze.load_bronze_wb', N'bronze.wb_countries',
            @filas, 0, @filas, DATEDIFF(SECOND, @t_inicio, @t_fin), N'OK'
        );

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO