/*
===============================================================================
Script:      02_proc_load_gold.sql
Propósito:   Carga completa e idempotente de la Capa Oro (4 dimensiones + 3 hechos):
             - Miembro desconocido (-1) en las 4 dimensiones
             - dim_fecha (2012-01-01 a 2017-12-31)
             - dim_cliente (SCD Tipo 1)
             - dim_producto (SCD Tipo 2)
             - dim_geografia (SCD Tipo 1; integra gs_orders + gs_people + wb_countries)
             - fact_ventas (conciliado por suma de ventas)
             - fact_devoluciones (conciliado por conteo y monto devuelto)
             - fact_envios (conciliado por pedidos únicos y costo de envío)
             - Cifras de control registradas en etl.dwh_load_log
Uso:         EXEC gold.load_gold;
===============================================================================
*/
USE DW_Dinamita;
GO

CREATE OR ALTER PROCEDURE gold.load_gold
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE
        @t_inicio        DATETIME2,
        @t_fin           DATETIME2,
        @filas_leidas    INT,
        @filas_cargadas  INT,
        @suma_origen     DECIMAL(18, 2),
        @suma_destino    DECIMAL(18, 2),
        @hoy             DATE = CAST(GETDATE() AS DATE);

    BEGIN TRY
        BEGIN TRANSACTION;

        /* =====================================================================
           0. MIEMBROS DESCONOCIDOS (-1) EN TODAS LAS DIMENSIONES
           ===================================================================== */
        IF NOT EXISTS (SELECT 1 FROM gold.dim_fecha WHERE fecha_key = -1)
        BEGIN
            INSERT INTO gold.dim_fecha (
                fecha_key, fecha, anio, trimestre, nombre_trimestre,
                mes, nombre_mes, anio_mes, dia, dia_semana, nombre_dia, es_fin_semana
            )
            VALUES (
                -1, NULL, 0, 0, N'N/A',
                0, N'Desconocido', '0000-00', 0, 0, N'Desconocido', 0
            );
        END;

        IF NOT EXISTS (SELECT 1 FROM gold.dim_cliente WHERE cliente_key = -1)
        BEGIN
            SET IDENTITY_INSERT gold.dim_cliente ON;
            INSERT INTO gold.dim_cliente (cliente_key, customer_id, segment)
            VALUES (-1, N'DESCONOCIDO', N'Desconocido');
            SET IDENTITY_INSERT gold.dim_cliente OFF;
        END;

        IF NOT EXISTS (SELECT 1 FROM gold.dim_producto WHERE producto_key = -1)
        BEGIN
            SET IDENTITY_INSERT gold.dim_producto ON;
            INSERT INTO gold.dim_producto (
                producto_key, product_id, product_name, category, sub_category,
                fecha_inicio_vigencia, fecha_fin_vigencia, es_vigente
            )
            VALUES (
                -1, N'DESCONOCIDO', N'Desconocido', N'Desconocido', N'Desconocido',
                '1900-01-01', NULL, 1
            );
            SET IDENTITY_INSERT gold.dim_producto OFF;
        END;

        IF NOT EXISTS (SELECT 1 FROM gold.dim_geografia WHERE geografia_key = -1)
        BEGIN
            SET IDENTITY_INSERT gold.dim_geografia ON;
            INSERT INTO gold.dim_geografia (
                geografia_key, market, region, country, state, city, postal_code,
                responsable_region, iso3_code, wb_region, income_level, capital_city
            )
            VALUES (
                -1, N'Desconocido', N'Desconocido', N'Desconocido', N'Desconocido',
                N'Desconocido', N'Sin código', N'Sin asignar',
                'N/A', N'No clasificado', N'No clasificado', N'No clasificado'
            );
            SET IDENTITY_INSERT gold.dim_geografia OFF;
        END;

        /* =====================================================================
           1. DIM_FECHA (2012-01-01 a 2017-12-31)
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        ;WITH cte_fechas AS (
            SELECT CAST('2012-01-01' AS DATE) AS fecha
            UNION ALL
            SELECT DATEADD(DAY, 1, fecha)
            FROM cte_fechas
            WHERE fecha < '2017-12-31'
        )
        INSERT INTO gold.dim_fecha (
            fecha_key, fecha, anio, trimestre, nombre_trimestre,
            mes, nombre_mes, anio_mes, dia, dia_semana, nombre_dia, es_fin_semana
        )
        SELECT
            CAST(CONVERT(CHAR(8), f.fecha, 112) AS INT) AS fecha_key,
            f.fecha,
            CAST(YEAR(f.fecha) AS SMALLINT)             AS anio,
            CAST(DATEPART(QUARTER, f.fecha) AS TINYINT) AS trimestre,
            N'T' + CAST(DATEPART(QUARTER, f.fecha) AS NVARCHAR(2)) AS nombre_trimestre,
            CAST(MONTH(f.fecha) AS TINYINT)             AS mes,
            CASE MONTH(f.fecha)
                WHEN 1  THEN N'Enero'      WHEN 2  THEN N'Febrero'
                WHEN 3  THEN N'Marzo'      WHEN 4  THEN N'Abril'
                WHEN 5  THEN N'Mayo'       WHEN 6  THEN N'Junio'
                WHEN 7  THEN N'Julio'      WHEN 8  THEN N'Agosto'
                WHEN 9  THEN N'Septiembre' WHEN 10 THEN N'Octubre'
                WHEN 11 THEN N'Noviembre'  WHEN 12 THEN N'Diciembre'
            END AS nombre_mes,
            CONVERT(CHAR(7), f.fecha, 120)              AS anio_mes,
            CAST(DAY(f.fecha) AS TINYINT)               AS dia,
            CAST((DATEDIFF(DAY, '19000101', f.fecha) % 7) + 1 AS TINYINT) AS dia_semana,
            CASE (DATEDIFF(DAY, '19000101', f.fecha) % 7) + 1
                WHEN 1 THEN N'Lunes'     WHEN 2 THEN N'Martes'
                WHEN 3 THEN N'Miércoles' WHEN 4 THEN N'Jueves'
                WHEN 5 THEN N'Viernes'   WHEN 6 THEN N'Sábado'
                WHEN 7 THEN N'Domingo'
            END AS nombre_dia,
            CASE WHEN ((DATEDIFF(DAY, '19000101', f.fecha) % 7) + 1) IN (6, 7)
                 THEN CAST(1 AS BIT) ELSE CAST(0 AS BIT)
            END AS es_fin_semana
        FROM cte_fechas f
        WHERE NOT EXISTS (
            SELECT 1 FROM gold.dim_fecha d
            WHERE d.fecha_key = CAST(CONVERT(CHAR(8), f.fecha, 112) AS INT)
        )
        OPTION (MAXRECURSION 3000);

        SELECT @filas_cargadas = COUNT(*) FROM gold.dim_fecha WHERE fecha_key <> -1;
        SET @filas_leidas = @filas_cargadas;
        SET @t_fin = SYSDATETIME();

        INSERT INTO etl.dwh_load_log (
            capa, proceso, tabla_destino, filas_leidas, filas_rechazadas,
            filas_cargadas, duracion_seg, estado
        )
        VALUES (
            N'GOLD', N'gold.load_gold', N'gold.dim_fecha', @filas_leidas, 0,
            @filas_cargadas, DATEDIFF(SECOND, @t_inicio, @t_fin), N'OK'
        );

        /* =====================================================================
           2. DIM_CLIENTE (SCD Tipo 1)
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        ;WITH src_cliente AS (
            SELECT DISTINCT o.customer_id, o.segment
            FROM silver.gs_orders o
        )
        UPDATE d
        SET d.segment = s.segment, d.fecha_actualizacion = SYSDATETIME()
        FROM gold.dim_cliente d
        INNER JOIN src_cliente s ON s.customer_id = d.customer_id
        WHERE d.segment <> s.segment;

        ;WITH src_cliente AS (
            SELECT DISTINCT o.customer_id, o.segment
            FROM silver.gs_orders o
        )
        INSERT INTO gold.dim_cliente (customer_id, segment)
        SELECT s.customer_id, s.segment
        FROM src_cliente s
        WHERE NOT EXISTS (
            SELECT 1 FROM gold.dim_cliente d WHERE d.customer_id = s.customer_id
        );

        SELECT @filas_leidas   = COUNT(DISTINCT customer_id) FROM silver.gs_orders;
        SELECT @filas_cargadas = COUNT(*) FROM gold.dim_cliente WHERE cliente_key <> -1;
        SET @t_fin = SYSDATETIME();

        INSERT INTO etl.dwh_load_log (
            capa, proceso, tabla_destino, filas_leidas, filas_rechazadas,
            filas_cargadas, duracion_seg, estado
        )
        VALUES (
            N'GOLD', N'gold.load_gold', N'gold.dim_cliente', @filas_leidas, 0,
            @filas_cargadas, DATEDIFF(SECOND, @t_inicio, @t_fin), N'OK'
        );

        /* =====================================================================
           3. DIM_PRODUCTO (SCD Tipo 2)
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        ;WITH src_producto AS (
            SELECT DISTINCT o.product_id, o.product_name, o.category, o.sub_category
            FROM silver.gs_orders o
        )
        UPDATE d
        SET d.fecha_fin_vigencia = @hoy, d.es_vigente = 0
        FROM gold.dim_producto d
        INNER JOIN src_producto s ON s.product_id = d.product_id
        WHERE d.es_vigente = 1
          AND d.producto_key <> -1
          AND (
              d.product_name <> s.product_name
              OR d.category  <> s.category
              OR d.sub_category <> s.sub_category
          );

        ;WITH src_producto AS (
            SELECT DISTINCT o.product_id, o.product_name, o.category, o.sub_category
            FROM silver.gs_orders o
        )
        INSERT INTO gold.dim_producto (
            product_id, product_name, category, sub_category,
            fecha_inicio_vigencia, fecha_fin_vigencia, es_vigente
        )
        SELECT s.product_id, s.product_name, s.category, s.sub_category, @hoy, NULL, 1
        FROM src_producto s
        WHERE NOT EXISTS (
            SELECT 1 FROM gold.dim_producto d
            WHERE d.product_id = s.product_id AND d.es_vigente = 1
        );

        SELECT @filas_leidas   = COUNT(DISTINCT product_id) FROM silver.gs_orders;
        SELECT @filas_cargadas = COUNT(*) FROM gold.dim_producto WHERE producto_key <> -1 AND es_vigente = 1;
        SET @t_fin = SYSDATETIME();

        INSERT INTO etl.dwh_load_log (
            capa, proceso, tabla_destino, filas_leidas, filas_rechazadas,
            filas_cargadas, duracion_seg, estado
        )
        VALUES (
            N'GOLD', N'gold.load_gold', N'gold.dim_producto', @filas_leidas, 0,
            @filas_cargadas, DATEDIFF(SECOND, @t_inicio, @t_fin), N'OK'
        );

        /* =====================================================================
           4. DIM_GEOGRAFIA (SCD Tipo 1: gs_orders + gs_people + wb_countries)
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        ;WITH src_geo AS (
            SELECT DISTINCT
                COALESCE(o.market,  N'Desconocido') AS market,
                COALESCE(o.region,  N'Desconocido') AS region,
                COALESCE(o.country, N'Desconocido') AS country,
                COALESCE(o.state,   N'Desconocido') AS state,
                COALESCE(o.city,    N'Desconocido') AS city,
                COALESCE(NULLIF(LTRIM(RTRIM(o.postal_code)), N''), N'Sin código') AS postal_code,
                COALESCE(p.person,       N'Sin asignar')    AS responsable_region,
                COALESCE(w.iso3_code,    'N/A')             AS iso3_code,
                COALESCE(w.wb_region,    N'No clasificado') AS wb_region,
                COALESCE(w.income_level, N'No clasificado') AS income_level,
                COALESCE(w.capital_city, N'No clasificado') AS capital_city
            FROM silver.gs_orders o
            LEFT JOIN silver.gs_people p
                ON p.region = o.region
            LEFT JOIN silver.wb_countries w
                ON LOWER(LTRIM(RTRIM(o.country))) = LOWER(w.country_name_std)
        )
        UPDATE d
        SET
            d.responsable_region  = s.responsable_region,
            d.iso3_code           = s.iso3_code,
            d.wb_region           = s.wb_region,
            d.income_level        = s.income_level,
            d.capital_city        = s.capital_city,
            d.fecha_actualizacion = SYSDATETIME()
        FROM gold.dim_geografia d
        INNER JOIN src_geo s
            ON  d.market      = s.market
            AND d.region      = s.region
            AND d.country     = s.country
            AND d.state       = s.state
            AND d.city        = s.city
            AND d.postal_code = s.postal_code
        WHERE d.responsable_region <> s.responsable_region
           OR d.iso3_code          <> s.iso3_code
           OR d.wb_region          <> s.wb_region
           OR d.income_level       <> s.income_level
           OR d.capital_city       <> s.capital_city;

        ;WITH src_geo AS (
            SELECT DISTINCT
                COALESCE(o.market,  N'Desconocido') AS market,
                COALESCE(o.region,  N'Desconocido') AS region,
                COALESCE(o.country, N'Desconocido') AS country,
                COALESCE(o.state,   N'Desconocido') AS state,
                COALESCE(o.city,    N'Desconocido') AS city,
                COALESCE(NULLIF(LTRIM(RTRIM(o.postal_code)), N''), N'Sin código') AS postal_code,
                COALESCE(p.person,       N'Sin asignar')    AS responsable_region,
                COALESCE(w.iso3_code,    'N/A')             AS iso3_code,
                COALESCE(w.wb_region,    N'No clasificado') AS wb_region,
                COALESCE(w.income_level, N'No clasificado') AS income_level,
                COALESCE(w.capital_city, N'No clasificado') AS capital_city
            FROM silver.gs_orders o
            LEFT JOIN silver.gs_people p
                ON p.region = o.region
            LEFT JOIN silver.wb_countries w
                ON LOWER(LTRIM(RTRIM(o.country))) = LOWER(w.country_name_std)
        )
        INSERT INTO gold.dim_geografia (
            market, region, country, state, city, postal_code,
            responsable_region, iso3_code, wb_region, income_level, capital_city
        )
        SELECT
            s.market, s.region, s.country, s.state, s.city, s.postal_code,
            s.responsable_region, s.iso3_code, s.wb_region, s.income_level, s.capital_city
        FROM src_geo s
        WHERE NOT EXISTS (
            SELECT 1 FROM gold.dim_geografia d
            WHERE d.market      = s.market
              AND d.region      = s.region
              AND d.country     = s.country
              AND d.state       = s.state
              AND d.city        = s.city
              AND d.postal_code = s.postal_code
        );

        SELECT @filas_leidas = COUNT(*)
        FROM (
            SELECT DISTINCT
                COALESCE(market,  N'Desconocido') AS market,
                COALESCE(region,  N'Desconocido') AS region,
                COALESCE(country, N'Desconocido') AS country,
                COALESCE(state,   N'Desconocido') AS state,
                COALESCE(city,    N'Desconocido') AS city,
                COALESCE(NULLIF(LTRIM(RTRIM(postal_code)), N''), N'Sin código') AS postal_code
            FROM silver.gs_orders
        ) t;
        SELECT @filas_cargadas = COUNT(*) FROM gold.dim_geografia WHERE geografia_key <> -1;
        SET @t_fin = SYSDATETIME();

        INSERT INTO etl.dwh_load_log (
            capa, proceso, tabla_destino, filas_leidas, filas_rechazadas,
            filas_cargadas, duracion_seg, estado
        )
        VALUES (
            N'GOLD', N'gold.load_gold', N'gold.dim_geografia', @filas_leidas, 0,
            @filas_cargadas, DATEDIFF(SECOND, @t_inicio, @t_fin), N'OK'
        );

        /* =====================================================================
           5. FACT_VENTAS (Hecho 1: línea de pedido)
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        TRUNCATE TABLE gold.fact_ventas;

        INSERT INTO gold.fact_ventas (
            row_id, order_id, fecha_pedido_key, fecha_envio_key,
            cliente_key, producto_key, geografia_key,
            ship_mode, order_priority,
            sales, quantity, discount, profit, shipping_cost,
            dias_envio, margen_pct, es_devuelto, es_perdida
        )
        SELECT
            o.row_id,
            o.order_id,
            COALESCE(fp.fecha_key,    -1) AS fecha_pedido_key,
            COALESCE(fe.fecha_key,    -1) AS fecha_envio_key,
            COALESCE(c.cliente_key,   -1) AS cliente_key,
            COALESCE(p.producto_key,  -1) AS producto_key,
            COALESCE(g.geografia_key, -1) AS geografia_key,
            o.ship_mode,
            o.order_priority,
            o.sales,
            o.quantity,
            o.discount,
            o.profit,
            o.shipping_cost,
            DATEDIFF(DAY, o.order_date, o.ship_date) AS dias_envio,
            CASE
                WHEN o.sales = 0 THEN NULL
                ELSE CAST((o.profit / NULLIF(o.sales, 0)) * 100.0 AS DECIMAL(12, 4))
            END AS margen_pct,
            CASE WHEN r.order_id IS NOT NULL THEN CAST(1 AS BIT) ELSE CAST(0 AS BIT) END AS es_devuelto,
            CASE WHEN o.profit < 0           THEN CAST(1 AS BIT) ELSE CAST(0 AS BIT) END AS es_perdida
        FROM silver.gs_orders o
        LEFT JOIN gold.dim_fecha fp
            ON fp.fecha_key = CAST(CONVERT(CHAR(8), o.order_date, 112) AS INT)
        LEFT JOIN gold.dim_fecha fe
            ON fe.fecha_key = CAST(CONVERT(CHAR(8), o.ship_date, 112) AS INT)
        LEFT JOIN gold.dim_cliente c
            ON c.customer_id = o.customer_id
        LEFT JOIN gold.dim_producto p
            ON p.product_id = o.product_id
           AND p.es_vigente = 1
        LEFT JOIN gold.dim_geografia g
            ON g.market      = COALESCE(o.market,  N'Desconocido')
           AND g.region      = COALESCE(o.region,  N'Desconocido')
           AND g.country     = COALESCE(o.country, N'Desconocido')
           AND g.state       = COALESCE(o.state,   N'Desconocido')
           AND g.city        = COALESCE(o.city,    N'Desconocido')
           AND g.postal_code = COALESCE(NULLIF(LTRIM(RTRIM(o.postal_code)), N''), N'Sin código')
        LEFT JOIN silver.gs_returns r
            ON r.order_id = o.order_id
           AND r.region   = o.region;

        SELECT @filas_leidas = COUNT(*), @suma_origen = CAST(SUM(sales) AS DECIMAL(18, 2))
        FROM silver.gs_orders;

        SELECT @filas_cargadas = COUNT(*), @suma_destino = CAST(SUM(sales) AS DECIMAL(18, 2))
        FROM gold.fact_ventas;

        SET @t_fin = SYSDATETIME();

        INSERT INTO etl.dwh_load_log (
            capa, proceso, tabla_destino, filas_leidas, filas_rechazadas,
            filas_cargadas, suma_origen, suma_destino, duracion_seg, estado
        )
        VALUES (
            N'GOLD', N'gold.load_gold', N'gold.fact_ventas',
            @filas_leidas, 0, @filas_cargadas,
            @suma_origen, @suma_destino,
            DATEDIFF(SECOND, @t_inicio, @t_fin),
            CASE WHEN @filas_leidas = @filas_cargadas AND @suma_origen = @suma_destino
                 THEN N'OK' ELSE N'ALERTA' END
        );

        /* =====================================================================
           6. FACT_DEVOLUCIONES (Hecho 2: pedido devuelto)
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        TRUNCATE TABLE gold.fact_devoluciones;

        ;WITH ventas_por_pedido_region AS (
            SELECT
                v.order_id,
                g.region,
                MIN(v.fecha_pedido_key) AS fecha_pedido_key,
                MIN(v.cliente_key)      AS cliente_key,
                MIN(v.geografia_key)    AS geografia_key,
                COUNT(*)                AS lineas_devueltas,
                SUM(v.quantity)         AS unidades_devueltas,
                SUM(v.sales)            AS monto_devuelto,
                SUM(v.profit)           AS ganancia_revertida,
                SUM(v.shipping_cost)    AS costo_envio_perdido,
                AVG(v.discount)         AS descuento_promedio
            FROM gold.fact_ventas v
            INNER JOIN gold.dim_geografia g ON g.geografia_key = v.geografia_key
            GROUP BY v.order_id, g.region
        )
        INSERT INTO gold.fact_devoluciones (
            order_id, region, fecha_pedido_key, cliente_key, geografia_key,
            lineas_devueltas, unidades_devueltas, monto_devuelto,
            ganancia_revertida, costo_envio_perdido, descuento_promedio
        )
        SELECT
            r.order_id,
            r.region,
            COALESCE(vp.fecha_pedido_key, -1),
            COALESCE(vp.cliente_key,      -1),
            COALESCE(vp.geografia_key,    -1),
            COALESCE(vp.lineas_devueltas,    0),
            COALESCE(vp.unidades_devueltas,  0),
            COALESCE(vp.monto_devuelto,      0),
            COALESCE(vp.ganancia_revertida,  0),
            COALESCE(vp.costo_envio_perdido, 0),
            COALESCE(vp.descuento_promedio,  0)
        FROM silver.gs_returns r
        LEFT JOIN ventas_por_pedido_region vp
            ON vp.order_id = r.order_id
           AND vp.region   = r.region;

        SELECT @filas_leidas = COUNT(*) FROM silver.gs_returns;
        SELECT @suma_origen  = CAST(COALESCE(SUM(sales), 0) AS DECIMAL(18, 2))
        FROM gold.fact_ventas
        WHERE es_devuelto = 1;

        SELECT @filas_cargadas = COUNT(*), @suma_destino = CAST(COALESCE(SUM(monto_devuelto), 0) AS DECIMAL(18, 2))
        FROM gold.fact_devoluciones;

        SET @t_fin = SYSDATETIME();

        INSERT INTO etl.dwh_load_log (
            capa, proceso, tabla_destino, filas_leidas, filas_rechazadas,
            filas_cargadas, suma_origen, suma_destino, duracion_seg, estado
        )
        VALUES (
            N'GOLD', N'gold.load_gold', N'gold.fact_devoluciones',
            @filas_leidas, 0, @filas_cargadas,
            @suma_origen, @suma_destino,
            DATEDIFF(SECOND, @t_inicio, @t_fin),
            CASE WHEN @filas_leidas = @filas_cargadas AND @suma_origen = @suma_destino
                 THEN N'OK' ELSE N'ALERTA' END
        );

        /* =====================================================================
           7. FACT_ENVIOS (Hecho 3: despacho/pedido logístico y cumplimiento SLA)
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        TRUNCATE TABLE gold.fact_envios;

        INSERT INTO gold.fact_envios (
            order_id, region, fecha_pedido_key, fecha_envio_key,
            cliente_key, geografia_key, ship_mode, order_priority,
            lineas_pedido, total_unidades, ventas_pedido, costo_envio_total,
            ratio_envio_venta_pct, dias_envio, sla_cumplido, es_devuelto
        )
        SELECT
            v.order_id,
            g.region,
            MIN(v.fecha_pedido_key) AS fecha_pedido_key,
            MAX(v.fecha_envio_key)  AS fecha_envio_key,
            MIN(v.cliente_key)      AS cliente_key,
            MIN(v.geografia_key)    AS geografia_key,
            MAX(v.ship_mode)        AS ship_mode,
            MAX(v.order_priority)   AS order_priority,
            COUNT(*)                AS lineas_pedido,
            SUM(v.quantity)         AS total_unidades,
            SUM(v.sales)            AS ventas_pedido,
            SUM(v.shipping_cost)    AS costo_envio_total,
            CASE
                WHEN SUM(v.sales) = 0 THEN NULL
                ELSE CAST((SUM(v.shipping_cost) / NULLIF(SUM(v.sales), 0)) * 100.0 AS DECIMAL(12, 4))
            END                     AS ratio_envio_venta_pct,
            MAX(v.dias_envio)       AS dias_envio,
            CASE
                WHEN MAX(v.ship_mode) = N'Same Day'       AND MAX(v.dias_envio) <= 0 THEN CAST(1 AS BIT)
                WHEN MAX(v.ship_mode) = N'First Class'    AND MAX(v.dias_envio) <= 3 THEN CAST(1 AS BIT)
                WHEN MAX(v.ship_mode) = N'Second Class'   AND MAX(v.dias_envio) <= 5 THEN CAST(1 AS BIT)
                WHEN MAX(v.ship_mode) = N'Standard Class' AND MAX(v.dias_envio) <= 7 THEN CAST(1 AS BIT)
                ELSE CAST(0 AS BIT)
            END                     AS sla_cumplido,
            CAST(MAX(CAST(v.es_devuelto AS TINYINT)) AS BIT) AS es_devuelto
        FROM gold.fact_ventas v
        INNER JOIN gold.dim_geografia g ON g.geografia_key = v.geografia_key
        GROUP BY v.order_id, g.region;

        SELECT @filas_leidas = COUNT(*)
        FROM (SELECT DISTINCT order_id, region FROM silver.gs_orders) t;

        SELECT @suma_origen = CAST(SUM(shipping_cost) AS DECIMAL(18, 2))
        FROM silver.gs_orders;

        SELECT @filas_cargadas = COUNT(*), @suma_destino = CAST(SUM(costo_envio_total) AS DECIMAL(18, 2))
        FROM gold.fact_envios;

        SET @t_fin = SYSDATETIME();

        INSERT INTO etl.dwh_load_log (
            capa, proceso, tabla_destino, filas_leidas, filas_rechazadas,
            filas_cargadas, suma_origen, suma_destino, duracion_seg, estado
        )
        VALUES (
            N'GOLD', N'gold.load_gold', N'gold.fact_envios',
            @filas_leidas, 0, @filas_cargadas,
            @suma_origen, @suma_destino,
            DATEDIFF(SECOND, @t_inicio, @t_fin),
            CASE WHEN @filas_leidas = @filas_cargadas AND @suma_origen = @suma_destino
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