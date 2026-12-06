/*
===============================================================================
Script:      03_wb_countries_silver.sql
Propósito:   Crea la tabla limpia silver.wb_countries y el procedimiento
             silver.load_silver_wb para transformar la 4ta fuente (JSON del
             Banco Mundial):
             - Rechaza agregados regionales y claves inválidas en
               etl.dwh_rejected_rows (trazabilidad en JSON)
             - Estandariza nombres oficiales del Banco Mundial en
               country_name_std para cruzar con silver.gs_orders
             - Convierte latitud/longitud a DECIMAL(9,6) y limpia vacíos
             - Registra cifras de control en etl.dwh_load_log (re-ejecutable)
Uso:         EXEC silver.load_silver_wb;
===============================================================================
*/
USE DW_Dinamita;
GO

IF OBJECT_ID(N'silver.wb_countries', N'U') IS NOT NULL
    DROP TABLE silver.wb_countries;
GO

CREATE TABLE silver.wb_countries (
    iso3_code        CHAR(3)        NOT NULL CONSTRAINT PK_silver_wb_countries PRIMARY KEY,
    iso2_code        NVARCHAR(10)   NULL,
    country_name_wb  NVARCHAR(255)  NOT NULL,
    country_name_std NVARCHAR(255)  NOT NULL,
    wb_region        NVARCHAR(255)  NOT NULL,
    income_level     NVARCHAR(255)  NOT NULL,
    lending_type     NVARCHAR(255)  NOT NULL,
    capital_city     NVARCHAR(255)  NOT NULL,
    longitude        DECIMAL(9, 6)  NULL,
    latitude         DECIMAL(9, 6)  NULL,
    dwh_create_date  DATETIME2      NOT NULL DEFAULT SYSDATETIME()
);
GO

CREATE OR ALTER PROCEDURE silver.load_silver_wb
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE
        @t_inicio         DATETIME2 = SYSDATETIME(),
        @t_fin            DATETIME2,
        @filas_leidas     INT,
        @filas_rechazadas INT,
        @filas_cargadas   INT;

    BEGIN TRY
        BEGIN TRANSACTION;

        SELECT @filas_leidas = COUNT(*) FROM bronze.wb_countries;

        -- Los rechazos se conservan como historial: cada fila queda asociada
        -- a su ejecución (etl.dwh_rejected_rows.ejecucion_id), por lo que
        -- re-ejecutar no altera Plata y permite comparar cargas sucesivas.

        -- 1. Registrar rechazos (agregados regionales o registros sin clave ISO-3 válida)
        INSERT INTO etl.dwh_rejected_rows (
            capa, tabla_origen, clave_registro, regla_incumplida, detalle_fila
        )
        SELECT
            N'Plata',
            N'bronze.wb_countries',
            LTRIM(RTRIM(b.iso3_code)),
            CASE
                WHEN NULLIF(LTRIM(RTRIM(b.iso3_code)), N'') IS NULL
                     OR LEN(LTRIM(RTRIM(b.iso3_code))) <> 3
                    THEN N'Código ISO-3 nulo o longitud inválida'
                WHEN LTRIM(RTRIM(b.wb_region)) = N'Aggregates'
                    THEN N'Registro corresponde a agregado regional (no es un país)'
                ELSE N'Nombre de país nulo o vacío'
            END AS regla_incumplida,
            (
                SELECT
                    b.iso3_code, b.iso2_code, b.country_name,
                    b.wb_region, b.income_level, b.capital_city
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER
            ) AS detalle_fila
        FROM bronze.wb_countries b
        WHERE NULLIF(LTRIM(RTRIM(b.iso3_code)), N'') IS NULL
           OR LEN(LTRIM(RTRIM(b.iso3_code))) <> 3
           OR NULLIF(LTRIM(RTRIM(b.country_name)), N'') IS NULL
           OR LTRIM(RTRIM(b.wb_region)) = N'Aggregates';

        SET @filas_rechazadas = @@ROWCOUNT;

        -- 2. Carga completa limpia y estandarizada en Plata
        TRUNCATE TABLE silver.wb_countries;

        ;WITH src_limpio AS (
            SELECT
                UPPER(LTRIM(RTRIM(b.iso3_code)))                                   AS iso3_code,
                NULLIF(UPPER(LTRIM(RTRIM(b.iso2_code))), N'')                      AS iso2_code,
                LTRIM(RTRIM(b.country_name))                                       AS country_name_wb,
                COALESCE(NULLIF(LTRIM(RTRIM(b.wb_region)), N''), N'No clasificado') AS wb_region,
                COALESCE(NULLIF(LTRIM(RTRIM(b.income_level)), N''), N'No clasificado') AS income_level,
                COALESCE(NULLIF(LTRIM(RTRIM(b.lending_type)), N''), N'No clasificado') AS lending_type,
                COALESCE(NULLIF(LTRIM(RTRIM(b.capital_city)), N''), N'Sin capital') AS capital_city,
                TRY_CONVERT(DECIMAL(9, 6), NULLIF(LTRIM(RTRIM(b.longitude)), N'')) AS longitude,
                TRY_CONVERT(DECIMAL(9, 6), NULLIF(LTRIM(RTRIM(b.latitude)), N''))  AS latitude,
                ROW_NUMBER() OVER (
                    PARTITION BY UPPER(LTRIM(RTRIM(b.iso3_code)))
                    ORDER BY b.country_name
                ) AS rn
            FROM bronze.wb_countries b
            WHERE NULLIF(LTRIM(RTRIM(b.iso3_code)), N'') IS NOT NULL
              AND LEN(LTRIM(RTRIM(b.iso3_code))) = 3
              AND NULLIF(LTRIM(RTRIM(b.country_name)), N'') IS NOT NULL
              AND COALESCE(LTRIM(RTRIM(b.wb_region)), N'') <> N'Aggregates'
        )
        INSERT INTO silver.wb_countries (
            iso3_code, iso2_code, country_name_wb, country_name_std,
            wb_region, income_level, lending_type, capital_city,
            longitude, latitude
        )
        SELECT
            CAST(iso3_code AS CHAR(3)),
            iso2_code,
            country_name_wb,
            -- Estandarización canónica para alinear nomenclatura Banco Mundial <-> Global Superstore
            CASE iso3_code
                WHEN N'BHS' THEN N'Bahamas'
                WHEN N'BRN' THEN N'Brunei'
                WHEN N'CIV' THEN N'Cote d''Ivoire'
                WHEN N'COD' THEN N'Democratic Republic of the Congo'
                WHEN N'COG' THEN N'Republic of the Congo'
                WHEN N'CPV' THEN N'Cape Verde'
                WHEN N'CZE' THEN N'Czech Republic'
                WHEN N'EGY' THEN N'Egypt'
                WHEN N'GMB' THEN N'The Gambia'
                WHEN N'HKG' THEN N'Hong Kong'
                WHEN N'IRN' THEN N'Iran'
                WHEN N'KGZ' THEN N'Kyrgyzstan'
                WHEN N'KOR' THEN N'South Korea'
                WHEN N'LAO' THEN N'Laos'
                WHEN N'MKD' THEN N'Macedonia'
                WHEN N'MMR' THEN N'Myanmar (Burma)'
                WHEN N'RUS' THEN N'Russia'
                WHEN N'SOM' THEN N'Somalia'
                WHEN N'SVK' THEN N'Slovakia'
                WHEN N'SWZ' THEN N'Swaziland'
                WHEN N'SYR' THEN N'Syria'
                WHEN N'TUR' THEN N'Turkey'
                WHEN N'VEN' THEN N'Venezuela'
                WHEN N'VNM' THEN N'Vietnam'
                WHEN N'YEM' THEN N'Yemen'
                ELSE country_name_wb
            END AS country_name_std,
            wb_region,
            income_level,
            lending_type,
            capital_city,
            longitude,
            latitude
        FROM src_limpio
        WHERE rn = 1;

        SET @filas_cargadas = @@ROWCOUNT;
        SET @t_fin = SYSDATETIME();

        -- 3. Cifras de control
        INSERT INTO etl.dwh_load_log (
            capa, proceso, tabla_destino, filas_leidas, filas_rechazadas,
            filas_cargadas, duracion_seg, estado
        )
        VALUES (
            N'Plata',
            N'silver.load_silver_wb',
            N'silver.wb_countries',
            @filas_leidas,
            @filas_rechazadas,
            @filas_cargadas,
            DATEDIFF(SECOND, @t_inicio, @t_fin),
            CASE WHEN @filas_leidas = (@filas_cargadas + @filas_rechazadas)
                 THEN N'OK' ELSE N'ALERTA' END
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