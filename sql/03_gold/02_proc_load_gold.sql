/*
===============================================================================
Script:      02_proc_load_gold.sql
Propósito:   Procedimiento gold.load_gold: carga completa e IDEMPOTENTE de la
             Capa Oro a partir de la Capa Plata.

  Por qué se puede ejecutar más de una vez sin duplicar datos:
    - Dimensiones: se cargan de forma incremental por clave de negocio
      (UPDATE de los atributos que cambiaron + INSERT de las claves nuevas).
      Las claves sustitutas existentes nunca cambian.
        * SCD Tipo 1 (sobrescribe): cliente, geografía, país, mercado,
          categoría, segmento, modo de envío, prioridad, tramo de descuento,
          responsable y catálogo de modelos.
        * SCD Tipo 2 (historia): producto (cierra la versión vigente y abre
          una nueva cuando cambia el nombre, la categoría o la subcategoría).
    - Hechos: recarga completa (TRUNCATE + INSERT) dentro de la transacción,
      resolviendo claves sustitutas con miembro desconocido (-1) si no hay
      coincidencia. El producto se resuelve con la versión SCD2 vigente en la
      fecha del pedido (prueba en sql/03_gold/05_prueba_scd2.sql).
    - Todo ocurre en UNA transacción: si algo falla, Oro queda como estaba.
    - Cada tabla registra sus cifras de control en etl.dwh_load_log.

  Los hechos de minería (fact_pronostico_ventas, fact_evaluacion_modelo,
  fact_segmentos_clientes, fact_riesgo_perdida, fact_pca_paises) y la
  dimensión dim_segmento_rfm los cargan los notebooks de Python.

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
        @proc           NVARCHAR(100) = N'gold.load_gold',
        @t_inicio       DATETIME2,
        @filas_leidas   INT,
        @filas_cargadas INT,
        @suma_origen    DECIMAL(18, 2),
        @suma_destino   DECIMAL(18, 2),
        @hoy            DATE = CAST(GETDATE() AS DATE);

    BEGIN TRY
        BEGIN TRANSACTION;

        /* =====================================================================
           0. MIEMBROS DESCONOCIDOS (-1) EN TODAS LAS DIMENSIONES
           ===================================================================== */
        IF NOT EXISTS (SELECT 1 FROM gold.dim_fecha WHERE fecha_key = -1)
            INSERT INTO gold.dim_fecha (fecha_key, fecha, anio, semestre, trimestre, nombre_trimestre,
                mes, nombre_mes, anio_mes, inicio_mes, semana_anio, dia, dia_semana, nombre_dia, es_fin_semana)
            VALUES (-1, NULL, 0, 0, 0, N'N/A', 0, N'Desconocido', '0000-00', NULL, 0, 0, 0, N'Desconocido', 0);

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
            INSERT INTO gold.dim_producto (producto_key, product_id, product_name, category, sub_category,
                fecha_inicio_vigencia, fecha_fin_vigencia, es_vigente)
            VALUES (-1, N'DESCONOCIDO', N'Desconocido', N'Desconocido', N'Desconocido', '1900-01-01', NULL, 1);
            SET IDENTITY_INSERT gold.dim_producto OFF;
        END;

        IF NOT EXISTS (SELECT 1 FROM gold.dim_geografia WHERE geografia_key = -1)
        BEGIN
            SET IDENTITY_INSERT gold.dim_geografia ON;
            INSERT INTO gold.dim_geografia (geografia_key, market, region, country, state, city, postal_code,
                responsable_region, iso3_code, wb_region, income_level, capital_city)
            VALUES (-1, N'Desconocido', N'Desconocido', N'Desconocido', N'Desconocido', N'Desconocido',
                N'Sin código', N'Sin asignar', 'N/A', N'No clasificado', N'No clasificado', N'No clasificado');
            SET IDENTITY_INSERT gold.dim_geografia OFF;
        END;

        IF NOT EXISTS (SELECT 1 FROM gold.dim_pais WHERE pais_key = -1)
        BEGIN
            SET IDENTITY_INSERT gold.dim_pais ON;
            INSERT INTO gold.dim_pais (pais_key, country, market, iso3_code, iso2_code, wb_region,
                income_level, lending_type, capital_city, latitude, longitude, tiene_dato_wb)
            VALUES (-1, N'Desconocido', N'Desconocido', 'N/A', N'N/A', N'No clasificado',
                N'No clasificado', N'No clasificado', N'No clasificado', NULL, NULL, 0);
            SET IDENTITY_INSERT gold.dim_pais OFF;
        END;

        IF NOT EXISTS (SELECT 1 FROM gold.dim_mercado WHERE mercado_key = -1)
        BEGIN
            SET IDENTITY_INSERT gold.dim_mercado ON;
            INSERT INTO gold.dim_mercado (mercado_key, market, mercado_es, num_regiones, num_paises)
            VALUES (-1, N'Desconocido', N'Desconocido', 0, 0);
            SET IDENTITY_INSERT gold.dim_mercado OFF;
        END;

        IF NOT EXISTS (SELECT 1 FROM gold.dim_categoria WHERE categoria_key = -1)
        BEGIN
            SET IDENTITY_INSERT gold.dim_categoria ON;
            INSERT INTO gold.dim_categoria (categoria_key, category, sub_category, categoria_es)
            VALUES (-1, N'Desconocido', N'Desconocido', N'Desconocido');
            SET IDENTITY_INSERT gold.dim_categoria OFF;
        END;

        IF NOT EXISTS (SELECT 1 FROM gold.dim_segmento WHERE segmento_key = -1)
        BEGIN
            SET IDENTITY_INSERT gold.dim_segmento ON;
            INSERT INTO gold.dim_segmento (segmento_key, segment, segmento_es)
            VALUES (-1, N'Desconocido', N'Desconocido');
            SET IDENTITY_INSERT gold.dim_segmento OFF;
        END;

        IF NOT EXISTS (SELECT 1 FROM gold.dim_modo_envio WHERE modo_envio_key = -1)
        BEGIN
            SET IDENTITY_INSERT gold.dim_modo_envio ON;
            INSERT INTO gold.dim_modo_envio (modo_envio_key, ship_mode, modo_envio_es, sla_dias_objetivo, orden)
            VALUES (-1, N'Desconocido', N'Desconocido', 7, 99);
            SET IDENTITY_INSERT gold.dim_modo_envio OFF;
        END;

        IF NOT EXISTS (SELECT 1 FROM gold.dim_prioridad WHERE prioridad_key = -1)
        BEGIN
            SET IDENTITY_INSERT gold.dim_prioridad ON;
            INSERT INTO gold.dim_prioridad (prioridad_key, order_priority, prioridad_es, orden)
            VALUES (-1, N'Desconocido', N'Desconocido', 99);
            SET IDENTITY_INSERT gold.dim_prioridad OFF;
        END;

        IF NOT EXISTS (SELECT 1 FROM gold.dim_tramo_descuento WHERE tramo_descuento_key = -1)
        BEGIN
            SET IDENTITY_INSERT gold.dim_tramo_descuento ON;
            INSERT INTO gold.dim_tramo_descuento (tramo_descuento_key, codigo_tramo, tramo,
                limite_inferior, limite_superior, orden)
            VALUES (-1, N'N/A', N'Desconocido', -1, -1, 99);
            SET IDENTITY_INSERT gold.dim_tramo_descuento OFF;
        END;

        IF NOT EXISTS (SELECT 1 FROM gold.dim_responsable WHERE responsable_key = -1)
        BEGIN
            SET IDENTITY_INSERT gold.dim_responsable ON;
            INSERT INTO gold.dim_responsable (responsable_key, region, market, responsable)
            VALUES (-1, N'Desconocido', N'Desconocido', N'Sin asignar');
            SET IDENTITY_INSERT gold.dim_responsable OFF;
        END;

        IF NOT EXISTS (SELECT 1 FROM gold.dim_modelo_ml WHERE modelo_key = -1)
        BEGIN
            SET IDENTITY_INSERT gold.dim_modelo_ml ON;
            INSERT INTO gold.dim_modelo_ml (modelo_key, codigo_modelo, nombre_modelo, familia, decision_id, notebook)
            VALUES (-1, N'DESCONOCIDO', N'Desconocido', N'N/A', 'NA', N'N/A');
            SET IDENTITY_INSERT gold.dim_modelo_ml OFF;
        END;

        IF NOT EXISTS (SELECT 1 FROM gold.dim_segmento_rfm WHERE segmento_rfm_key = -1)
        BEGIN
            SET IDENTITY_INSERT gold.dim_segmento_rfm ON;
            INSERT INTO gold.dim_segmento_rfm (segmento_rfm_key, cluster_id, nombre_segmento, descripcion, accion_recomendada)
            VALUES (-1, -1, N'Sin segmento', N'Cliente aún no segmentado', N'Ejecutar el notebook de K-Means');
            SET IDENTITY_INSERT gold.dim_segmento_rfm OFF;
        END;

        /* =====================================================================
           1. DIM_FECHA (generada: 2012-01-01 a 2017-12-31)
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        ;WITH n AS (
            SELECT TOP (DATEDIFF(DAY, '2012-01-01', '2017-12-31') + 1)
                   ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS i
            FROM sys.all_objects a CROSS JOIN sys.all_objects b
        ),
        f AS (
            SELECT DATEADD(DAY, i, CAST('2012-01-01' AS DATE)) AS fecha FROM n
        ),
        d AS (
            SELECT fecha, (DATEDIFF(DAY, '19000101', fecha) % 7) + 1 AS dsem FROM f
        )
        INSERT INTO gold.dim_fecha (fecha_key, fecha, anio, semestre, trimestre, nombre_trimestre,
            mes, nombre_mes, anio_mes, inicio_mes, semana_anio, dia, dia_semana, nombre_dia, es_fin_semana)
        SELECT
            CAST(CONVERT(CHAR(8), d.fecha, 112) AS INT),
            d.fecha,
            YEAR(d.fecha),
            CASE WHEN MONTH(d.fecha) <= 6 THEN 1 ELSE 2 END,
            DATEPART(QUARTER, d.fecha),
            N'T' + CAST(DATEPART(QUARTER, d.fecha) AS NVARCHAR(1)),
            MONTH(d.fecha),
            CHOOSE(MONTH(d.fecha), N'Enero', N'Febrero', N'Marzo', N'Abril', N'Mayo', N'Junio',
                   N'Julio', N'Agosto', N'Septiembre', N'Octubre', N'Noviembre', N'Diciembre'),
            CONVERT(CHAR(7), d.fecha, 120),
            DATEFROMPARTS(YEAR(d.fecha), MONTH(d.fecha), 1),
            DATEPART(ISO_WEEK, d.fecha),
            DAY(d.fecha),
            d.dsem,
            CHOOSE(d.dsem, N'Lunes', N'Martes', N'Miércoles', N'Jueves', N'Viernes', N'Sábado', N'Domingo'),
            CASE WHEN d.dsem IN (6, 7) THEN 1 ELSE 0 END
        FROM d
        WHERE NOT EXISTS (SELECT 1 FROM gold.dim_fecha x
                          WHERE x.fecha_key = CAST(CONVERT(CHAR(8), d.fecha, 112) AS INT));

        SET @filas_leidas = DATEDIFF(DAY, '2012-01-01', '2017-12-31') + 1;
        SELECT @filas_cargadas = COUNT(*) FROM gold.dim_fecha WHERE fecha_key <> -1;
        EXEC etl.registrar_log N'Oro', @proc, N'gold.dim_fecha', @filas_leidas, 0, @filas_cargadas, NULL, NULL, @t_inicio;

        /* =====================================================================
           2. DIM_CLIENTE (SCD Tipo 1)
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        ;WITH s AS (SELECT DISTINCT customer_id, segment FROM silver.gs_orders)
        UPDATE d SET d.segment = s.segment, d.fecha_actualizacion = SYSDATETIME()
        FROM gold.dim_cliente d JOIN s ON s.customer_id = d.customer_id
        WHERE d.segment <> s.segment;

        ;WITH s AS (SELECT DISTINCT customer_id, segment FROM silver.gs_orders)
        INSERT INTO gold.dim_cliente (customer_id, segment)
        SELECT s.customer_id, s.segment FROM s
        WHERE NOT EXISTS (SELECT 1 FROM gold.dim_cliente d WHERE d.customer_id = s.customer_id);

        SELECT @filas_leidas   = COUNT(DISTINCT customer_id) FROM silver.gs_orders;
        SELECT @filas_cargadas = COUNT(*) FROM gold.dim_cliente WHERE cliente_key <> -1;
        EXEC etl.registrar_log N'Oro', @proc, N'gold.dim_cliente', @filas_leidas, 0, @filas_cargadas, NULL, NULL, @t_inicio;

        /* =====================================================================
           3. DIM_PRODUCTO (SCD Tipo 2)
              - Primera versión: vigente desde la primera venta del producto.
              - Cambio de nombre/categoría/subcategoría: se cierra la versión
                vigente (fecha_fin = ayer, es_vigente = 0) y se abre otra desde hoy.
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        ;WITH s AS (
            SELECT product_id, MAX(product_name) AS product_name,
                   MAX(category) AS category, MAX(sub_category) AS sub_category,
                   MIN(order_date) AS primera_venta
            FROM silver.gs_orders GROUP BY product_id
        )
        UPDATE d
        SET d.fecha_fin_vigencia = DATEADD(DAY, -1, @hoy), d.es_vigente = 0
        FROM gold.dim_producto d JOIN s ON s.product_id = d.product_id
        WHERE d.es_vigente = 1 AND d.producto_key <> -1
          AND (d.product_name <> s.product_name OR d.category <> s.category OR d.sub_category <> s.sub_category);

        ;WITH s AS (
            SELECT product_id, MAX(product_name) AS product_name,
                   MAX(category) AS category, MAX(sub_category) AS sub_category,
                   MIN(order_date) AS primera_venta
            FROM silver.gs_orders GROUP BY product_id
        )
        INSERT INTO gold.dim_producto (product_id, product_name, category, sub_category,
                                       fecha_inicio_vigencia, fecha_fin_vigencia, es_vigente)
        SELECT s.product_id, s.product_name, s.category, s.sub_category,
               CASE WHEN EXISTS (SELECT 1 FROM gold.dim_producto h WHERE h.product_id = s.product_id)
                    THEN @hoy ELSE s.primera_venta END,
               NULL, 1
        FROM s
        WHERE NOT EXISTS (SELECT 1 FROM gold.dim_producto d WHERE d.product_id = s.product_id AND d.es_vigente = 1);

        SELECT @filas_leidas   = COUNT(DISTINCT product_id) FROM silver.gs_orders;
        SELECT @filas_cargadas = COUNT(*) FROM gold.dim_producto WHERE producto_key <> -1 AND es_vigente = 1;
        EXEC etl.registrar_log N'Oro', @proc, N'gold.dim_producto', @filas_leidas, 0, @filas_cargadas, NULL, NULL, @t_inicio;

        /* =====================================================================
           4. DIM_GEOGRAFIA (SCD Tipo 1: orders + people + Banco Mundial)
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        SELECT DISTINCT
            COALESCE(o.market,  N'Desconocido') AS market,
            COALESCE(o.region,  N'Desconocido') AS region,
            COALESCE(o.country, N'Desconocido') AS country,
            COALESCE(o.state,   N'Desconocido') AS state,
            COALESCE(o.city,    N'Desconocido') AS city,
            COALESCE(NULLIF(TRIM(o.postal_code), N''), N'Sin código') AS postal_code,
            COALESCE(p.person,       N'Sin asignar')    AS responsable_region,
            COALESCE(w.iso3_code,    'N/A')             AS iso3_code,
            COALESCE(w.wb_region,    N'No clasificado') AS wb_region,
            COALESCE(w.income_level, N'No clasificado') AS income_level,
            COALESCE(w.capital_city, N'No clasificado') AS capital_city
        INTO #src_geo
        FROM silver.gs_orders o
        LEFT JOIN silver.gs_people p    ON p.region = o.region
        LEFT JOIN silver.wb_countries w ON LOWER(TRIM(o.country)) = LOWER(w.country_name_std);

        UPDATE d
        SET d.responsable_region = s.responsable_region, d.iso3_code = s.iso3_code,
            d.wb_region = s.wb_region, d.income_level = s.income_level,
            d.capital_city = s.capital_city, d.fecha_actualizacion = SYSDATETIME()
        FROM gold.dim_geografia d
        JOIN #src_geo s
          ON d.market = s.market AND d.region = s.region AND d.country = s.country
         AND d.state = s.state AND d.city = s.city AND d.postal_code = s.postal_code
        WHERE d.responsable_region <> s.responsable_region OR d.iso3_code <> s.iso3_code
           OR d.wb_region <> s.wb_region OR d.income_level <> s.income_level
           OR d.capital_city <> s.capital_city;

        INSERT INTO gold.dim_geografia (market, region, country, state, city, postal_code,
            responsable_region, iso3_code, wb_region, income_level, capital_city)
        SELECT s.market, s.region, s.country, s.state, s.city, s.postal_code,
               s.responsable_region, s.iso3_code, s.wb_region, s.income_level, s.capital_city
        FROM #src_geo s
        WHERE NOT EXISTS (
            SELECT 1 FROM gold.dim_geografia d
            WHERE d.market = s.market AND d.region = s.region AND d.country = s.country
              AND d.state = s.state AND d.city = s.city AND d.postal_code = s.postal_code);

        SELECT @filas_leidas   = COUNT(*) FROM #src_geo;
        SELECT @filas_cargadas = COUNT(*) FROM gold.dim_geografia WHERE geografia_key <> -1;
        EXEC etl.registrar_log N'Oro', @proc, N'gold.dim_geografia', @filas_leidas, 0, @filas_cargadas, NULL, NULL, @t_inicio;

        /* =====================================================================
           5. DIM_PAIS (SCD Tipo 1: países de orders + atributos del Banco Mundial)
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        SELECT
            o.country,
            MAX(o.market)                                   AS market,
            COALESCE(MAX(w.iso3_code), 'N/A')               AS iso3_code,
            COALESCE(MAX(w.iso2_code), N'N/A')              AS iso2_code,
            COALESCE(MAX(w.wb_region), N'No clasificado')   AS wb_region,
            COALESCE(MAX(w.income_level), N'No clasificado') AS income_level,
            COALESCE(MAX(w.lending_type), N'No clasificado') AS lending_type,
            COALESCE(MAX(w.capital_city), N'No clasificado') AS capital_city,
            MAX(w.latitude)                                 AS latitude,
            MAX(w.longitude)                                AS longitude,
            CASE WHEN MAX(w.iso3_code) IS NULL THEN 0 ELSE 1 END AS tiene_dato_wb
        INTO #src_pais
        FROM silver.gs_orders o
        LEFT JOIN silver.wb_countries w ON LOWER(TRIM(o.country)) = LOWER(w.country_name_std)
        WHERE o.country IS NOT NULL
        GROUP BY o.country;

        UPDATE d
        SET d.market = s.market, d.iso3_code = s.iso3_code, d.iso2_code = s.iso2_code,
            d.wb_region = s.wb_region, d.income_level = s.income_level,
            d.lending_type = s.lending_type, d.capital_city = s.capital_city,
            d.latitude = s.latitude, d.longitude = s.longitude,
            d.tiene_dato_wb = s.tiene_dato_wb, d.fecha_actualizacion = SYSDATETIME()
        FROM gold.dim_pais d JOIN #src_pais s ON s.country = d.country
        WHERE d.market <> s.market OR d.iso3_code <> s.iso3_code OR d.wb_region <> s.wb_region
           OR d.income_level <> s.income_level OR d.lending_type <> s.lending_type
           OR d.capital_city <> s.capital_city OR d.tiene_dato_wb <> s.tiene_dato_wb
           OR ISNULL(d.latitude, 999) <> ISNULL(s.latitude, 999)
           OR ISNULL(d.longitude, 999) <> ISNULL(s.longitude, 999);

        INSERT INTO gold.dim_pais (country, market, iso3_code, iso2_code, wb_region, income_level,
            lending_type, capital_city, latitude, longitude, tiene_dato_wb)
        SELECT s.country, s.market, s.iso3_code, s.iso2_code, s.wb_region, s.income_level,
               s.lending_type, s.capital_city, s.latitude, s.longitude, s.tiene_dato_wb
        FROM #src_pais s
        WHERE NOT EXISTS (SELECT 1 FROM gold.dim_pais d WHERE d.country = s.country);

        SELECT @filas_leidas   = COUNT(*) FROM #src_pais;
        SELECT @filas_cargadas = COUNT(*) FROM gold.dim_pais WHERE pais_key <> -1;
        EXEC etl.registrar_log N'Oro', @proc, N'gold.dim_pais', @filas_leidas, 0, @filas_cargadas, NULL, NULL, @t_inicio;

        /* =====================================================================
           6. DIM_MERCADO (SCD Tipo 1)
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        SELECT
            market,
            CASE market
                WHEN N'Asia Pacific' THEN N'Asia Pacífico'
                WHEN N'Europe'       THEN N'Europa'
                WHEN N'Africa'       THEN N'África'
                WHEN N'USCA'         THEN N'EE. UU. y Canadá'
                WHEN N'LATAM'        THEN N'Latinoamérica'
                ELSE market
            END                       AS mercado_es,
            COUNT(DISTINCT region)    AS num_regiones,
            COUNT(DISTINCT country)   AS num_paises
        INTO #src_mercado
        FROM silver.gs_orders
        WHERE market IS NOT NULL
        GROUP BY market;

        UPDATE d SET d.mercado_es = s.mercado_es, d.num_regiones = s.num_regiones, d.num_paises = s.num_paises
        FROM gold.dim_mercado d JOIN #src_mercado s ON s.market = d.market
        WHERE d.mercado_es <> s.mercado_es OR d.num_regiones <> s.num_regiones OR d.num_paises <> s.num_paises;

        INSERT INTO gold.dim_mercado (market, mercado_es, num_regiones, num_paises)
        SELECT s.market, s.mercado_es, s.num_regiones, s.num_paises FROM #src_mercado s
        WHERE NOT EXISTS (SELECT 1 FROM gold.dim_mercado d WHERE d.market = s.market);

        SELECT @filas_leidas   = COUNT(*) FROM #src_mercado;
        SELECT @filas_cargadas = COUNT(*) FROM gold.dim_mercado WHERE mercado_key <> -1;
        EXEC etl.registrar_log N'Oro', @proc, N'gold.dim_mercado', @filas_leidas, 0, @filas_cargadas, NULL, NULL, @t_inicio;

        /* =====================================================================
           7. DIM_CATEGORIA (SCD Tipo 1; categoría > subcategoría)
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        SELECT DISTINCT
            category, sub_category,
            CASE category
                WHEN N'Furniture'       THEN N'Muebles'
                WHEN N'Office Supplies' THEN N'Material de oficina'
                WHEN N'Technology'      THEN N'Tecnología'
                ELSE category
            END AS categoria_es
        INTO #src_categoria
        FROM silver.gs_orders
        WHERE category IS NOT NULL AND sub_category IS NOT NULL;

        UPDATE d SET d.categoria_es = s.categoria_es
        FROM gold.dim_categoria d
        JOIN #src_categoria s ON s.category = d.category AND s.sub_category = d.sub_category
        WHERE d.categoria_es <> s.categoria_es;

        INSERT INTO gold.dim_categoria (category, sub_category, categoria_es)
        SELECT s.category, s.sub_category, s.categoria_es FROM #src_categoria s
        WHERE NOT EXISTS (SELECT 1 FROM gold.dim_categoria d
                          WHERE d.category = s.category AND d.sub_category = s.sub_category);

        SELECT @filas_leidas   = COUNT(*) FROM #src_categoria;
        SELECT @filas_cargadas = COUNT(*) FROM gold.dim_categoria WHERE categoria_key <> -1;
        EXEC etl.registrar_log N'Oro', @proc, N'gold.dim_categoria', @filas_leidas, 0, @filas_cargadas, NULL, NULL, @t_inicio;

        /* =====================================================================
           8. DIM_SEGMENTO (SCD Tipo 1)
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        SELECT DISTINCT
            segment,
            CASE segment
                WHEN N'Consumer'    THEN N'Consumidor'
                WHEN N'Corporate'   THEN N'Corporativo'
                WHEN N'Home Office' THEN N'Oficina en casa'
                ELSE segment
            END AS segmento_es
        INTO #src_segmento
        FROM silver.gs_orders
        WHERE segment IS NOT NULL;

        UPDATE d SET d.segmento_es = s.segmento_es
        FROM gold.dim_segmento d JOIN #src_segmento s ON s.segment = d.segment
        WHERE d.segmento_es <> s.segmento_es;

        INSERT INTO gold.dim_segmento (segment, segmento_es)
        SELECT s.segment, s.segmento_es FROM #src_segmento s
        WHERE NOT EXISTS (SELECT 1 FROM gold.dim_segmento d WHERE d.segment = s.segment);

        SELECT @filas_leidas   = COUNT(*) FROM #src_segmento;
        SELECT @filas_cargadas = COUNT(*) FROM gold.dim_segmento WHERE segmento_key <> -1;
        EXEC etl.registrar_log N'Oro', @proc, N'gold.dim_segmento', @filas_leidas, 0, @filas_cargadas, NULL, NULL, @t_inicio;

        /* =====================================================================
           9. DIM_MODO_ENVIO (SCD Tipo 1; SLA objetivo = política de servicio)
              Same Day: 0 días | First Class: 2 | Second Class: 3 | Standard: 5
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        SELECT DISTINCT
            ship_mode,
            CASE ship_mode
                WHEN N'Same Day'       THEN N'Mismo día'
                WHEN N'First Class'    THEN N'Primera clase'
                WHEN N'Second Class'   THEN N'Segunda clase'
                WHEN N'Standard Class' THEN N'Estándar'
                ELSE ship_mode
            END AS modo_envio_es,
            CASE ship_mode
                WHEN N'Same Day'       THEN 0
                WHEN N'First Class'    THEN 2
                WHEN N'Second Class'   THEN 3
                WHEN N'Standard Class' THEN 5
                ELSE 7
            END AS sla_dias_objetivo,
            CASE ship_mode
                WHEN N'Same Day'       THEN 1
                WHEN N'First Class'    THEN 2
                WHEN N'Second Class'   THEN 3
                WHEN N'Standard Class' THEN 4
                ELSE 9
            END AS orden
        INTO #src_modo
        FROM silver.gs_orders
        WHERE ship_mode IS NOT NULL;

        UPDATE d SET d.modo_envio_es = s.modo_envio_es, d.sla_dias_objetivo = s.sla_dias_objetivo, d.orden = s.orden
        FROM gold.dim_modo_envio d JOIN #src_modo s ON s.ship_mode = d.ship_mode
        WHERE d.modo_envio_es <> s.modo_envio_es OR d.sla_dias_objetivo <> s.sla_dias_objetivo OR d.orden <> s.orden;

        INSERT INTO gold.dim_modo_envio (ship_mode, modo_envio_es, sla_dias_objetivo, orden)
        SELECT s.ship_mode, s.modo_envio_es, s.sla_dias_objetivo, s.orden FROM #src_modo s
        WHERE NOT EXISTS (SELECT 1 FROM gold.dim_modo_envio d WHERE d.ship_mode = s.ship_mode);

        SELECT @filas_leidas   = COUNT(*) FROM #src_modo;
        SELECT @filas_cargadas = COUNT(*) FROM gold.dim_modo_envio WHERE modo_envio_key <> -1;
        EXEC etl.registrar_log N'Oro', @proc, N'gold.dim_modo_envio', @filas_leidas, 0, @filas_cargadas, NULL, NULL, @t_inicio;

        /* =====================================================================
           10. DIM_PRIORIDAD (SCD Tipo 1)
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        SELECT DISTINCT
            order_priority,
            CASE order_priority
                WHEN N'Critical' THEN N'Crítica' WHEN N'High' THEN N'Alta'
                WHEN N'Medium'   THEN N'Media'   WHEN N'Low'  THEN N'Baja'
                ELSE order_priority
            END AS prioridad_es,
            CASE order_priority
                WHEN N'Critical' THEN 1 WHEN N'High' THEN 2
                WHEN N'Medium'   THEN 3 WHEN N'Low'  THEN 4
                ELSE 9
            END AS orden
        INTO #src_prioridad
        FROM silver.gs_orders
        WHERE order_priority IS NOT NULL;

        UPDATE d SET d.prioridad_es = s.prioridad_es, d.orden = s.orden
        FROM gold.dim_prioridad d JOIN #src_prioridad s ON s.order_priority = d.order_priority
        WHERE d.prioridad_es <> s.prioridad_es OR d.orden <> s.orden;

        INSERT INTO gold.dim_prioridad (order_priority, prioridad_es, orden)
        SELECT s.order_priority, s.prioridad_es, s.orden FROM #src_prioridad s
        WHERE NOT EXISTS (SELECT 1 FROM gold.dim_prioridad d WHERE d.order_priority = s.order_priority);

        SELECT @filas_leidas   = COUNT(*) FROM #src_prioridad;
        SELECT @filas_cargadas = COUNT(*) FROM gold.dim_prioridad WHERE prioridad_key <> -1;
        EXEC etl.registrar_log N'Oro', @proc, N'gold.dim_prioridad', @filas_leidas, 0, @filas_cargadas, NULL, NULL, @t_inicio;

        /* =====================================================================
           11. DIM_TRAMO_DESCUENTO (SCD Tipo 1; bandas de la política comercial)
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        SELECT codigo_tramo, tramo, limite_inferior, limite_superior, orden
        INTO #src_tramo
        FROM (VALUES
            (N'T0', N'Sin descuento (0 %)',     CAST(0.0000 AS DECIMAL(6,4)), CAST(0.0000 AS DECIMAL(6,4)), 1),
            (N'T1', N'Bajo (hasta 10 %)',       0.0000, 0.1000, 2),
            (N'T2', N'Moderado (10 % - 20 %)',  0.1000, 0.2000, 3),
            (N'T3', N'Alto (20 % - 40 %)',      0.2000, 0.4000, 4),
            (N'T4', N'Crítico (más de 40 %)',   0.4000, 1.0000, 5)
        ) AS v(codigo_tramo, tramo, limite_inferior, limite_superior, orden);

        UPDATE d SET d.tramo = s.tramo, d.limite_inferior = s.limite_inferior,
                     d.limite_superior = s.limite_superior, d.orden = s.orden
        FROM gold.dim_tramo_descuento d JOIN #src_tramo s ON s.codigo_tramo = d.codigo_tramo
        WHERE d.tramo <> s.tramo OR d.limite_inferior <> s.limite_inferior
           OR d.limite_superior <> s.limite_superior OR d.orden <> s.orden;

        INSERT INTO gold.dim_tramo_descuento (codigo_tramo, tramo, limite_inferior, limite_superior, orden)
        SELECT s.codigo_tramo, s.tramo, s.limite_inferior, s.limite_superior, s.orden FROM #src_tramo s
        WHERE NOT EXISTS (SELECT 1 FROM gold.dim_tramo_descuento d WHERE d.codigo_tramo = s.codigo_tramo);

        SELECT @filas_leidas   = COUNT(*) FROM #src_tramo;
        SELECT @filas_cargadas = COUNT(*) FROM gold.dim_tramo_descuento WHERE tramo_descuento_key <> -1;
        EXEC etl.registrar_log N'Oro', @proc, N'gold.dim_tramo_descuento', @filas_leidas, 0, @filas_cargadas, NULL, NULL, @t_inicio;

        /* =====================================================================
           12. DIM_RESPONSABLE (SCD Tipo 1; people.csv + mercado de orders)
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        SELECT
            p.region,
            COALESCE(m.market, N'Sin ventas') AS market,
            p.person AS responsable
        INTO #src_resp
        FROM silver.gs_people p
        LEFT JOIN (SELECT region, MAX(market) AS market FROM silver.gs_orders GROUP BY region) m
               ON m.region = p.region;

        UPDATE d SET d.market = s.market, d.responsable = s.responsable, d.fecha_actualizacion = SYSDATETIME()
        FROM gold.dim_responsable d JOIN #src_resp s ON s.region = d.region
        WHERE d.market <> s.market OR d.responsable <> s.responsable;

        INSERT INTO gold.dim_responsable (region, market, responsable)
        SELECT s.region, s.market, s.responsable FROM #src_resp s
        WHERE NOT EXISTS (SELECT 1 FROM gold.dim_responsable d WHERE d.region = s.region);

        SELECT @filas_leidas   = COUNT(*) FROM #src_resp;
        SELECT @filas_cargadas = COUNT(*) FROM gold.dim_responsable WHERE responsable_key <> -1;
        EXEC etl.registrar_log N'Oro', @proc, N'gold.dim_responsable', @filas_leidas, 0, @filas_cargadas, NULL, NULL, @t_inicio;

        /* =====================================================================
           13. DIM_MODELO_ML (catálogo de los modelos de la matriz de decisiones)
               Los notebooks completan parametros, es_modelo_elegido y fecha.
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        SELECT codigo_modelo, nombre_modelo, familia, decision_id, notebook
        INTO #src_modelo
        FROM (VALUES
            (N'PROPHET',          N'Prophet (Meta)',                  N'Series temporales', 'D1', N'01_prophet.ipynb'),
            (N'ARIMA',            N'SARIMA (ARIMA estacional)',       N'Series temporales', 'D1', N'02_arima_y_comparacion.ipynb'),
            (N'NAIVE_ESTACIONAL', N'Naive estacional (referencia)',   N'Línea base',        'D1', N'02_arima_y_comparacion.ipynb'),
            (N'KMEANS_RFM',       N'K-Means sobre RFM',               N'Agrupamiento',      'D2', N'03_kmeans_clientes.ipynb'),
            (N'ARBOL_PERDIDA',    N'Árbol de decisión (CART)',        N'Clasificación',     'D3', N'04_arbol_rentabilidad.ipynb'),
            (N'PCA_PAISES',       N'Análisis de componentes principales', N'Reducción de dimensionalidad', 'D6', N'05_pca_paises.ipynb')
        ) AS v(codigo_modelo, nombre_modelo, familia, decision_id, notebook);

        UPDATE d SET d.nombre_modelo = s.nombre_modelo, d.familia = s.familia,
                     d.decision_id = s.decision_id, d.notebook = s.notebook
        FROM gold.dim_modelo_ml d JOIN #src_modelo s ON s.codigo_modelo = d.codigo_modelo
        WHERE d.nombre_modelo <> s.nombre_modelo OR d.familia <> s.familia
           OR d.decision_id <> s.decision_id OR d.notebook <> s.notebook;

        INSERT INTO gold.dim_modelo_ml (codigo_modelo, nombre_modelo, familia, decision_id, notebook)
        SELECT s.codigo_modelo, s.nombre_modelo, s.familia, s.decision_id, s.notebook FROM #src_modelo s
        WHERE NOT EXISTS (SELECT 1 FROM gold.dim_modelo_ml d WHERE d.codigo_modelo = s.codigo_modelo);

        SELECT @filas_leidas   = COUNT(*) FROM #src_modelo;
        SELECT @filas_cargadas = COUNT(*) FROM gold.dim_modelo_ml WHERE modelo_key <> -1;
        EXEC etl.registrar_log N'Oro', @proc, N'gold.dim_modelo_ml', @filas_leidas, 0, @filas_cargadas, NULL, NULL, @t_inicio;

        /* =====================================================================
           H1. FACT_VENTAS (grano: línea de pedido)
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        TRUNCATE TABLE gold.fact_ventas;

        INSERT INTO gold.fact_ventas (
            row_id, order_id, fecha_pedido_key, fecha_envio_key, cliente_key, producto_key,
            geografia_key, modo_envio_key, prioridad_key, tramo_descuento_key,
            sales, quantity, discount, profit, shipping_cost,
            dias_envio, margen_pct, es_devuelto, es_perdida
        )
        SELECT
            o.row_id,
            o.order_id,
            COALESCE(fp.fecha_key, -1),
            COALESCE(fe.fecha_key, -1),
            COALESCE(c.cliente_key, -1),
            COALESCE(p.producto_key, -1),
            COALESCE(g.geografia_key, -1),
            COALESCE(me.modo_envio_key, -1),
            COALESCE(pr.prioridad_key, -1),
            COALESCE(t.tramo_descuento_key, -1),
            o.sales, o.quantity, o.discount, o.profit, o.shipping_cost,
            DATEDIFF(DAY, o.order_date, o.ship_date),
            CASE WHEN o.sales = 0 THEN NULL
                 ELSE CAST(o.profit / o.sales * 100.0 AS DECIMAL(12, 4)) END,
            CASE WHEN r.order_id IS NOT NULL THEN 1 ELSE 0 END,
            CASE WHEN o.profit < 0 THEN 1 ELSE 0 END
        FROM silver.gs_orders o
        LEFT JOIN gold.dim_fecha fp      ON fp.fecha_key = CAST(CONVERT(CHAR(8), o.order_date, 112) AS INT)
        LEFT JOIN gold.dim_fecha fe      ON fe.fecha_key = CAST(CONVERT(CHAR(8), o.ship_date, 112) AS INT)
        LEFT JOIN gold.dim_cliente c     ON c.customer_id = o.customer_id
        -- SCD Tipo 2: cada venta toma la versión del producto vigente en la fecha del pedido
        LEFT JOIN gold.dim_producto p    ON p.product_id = o.product_id
                                        AND o.order_date >= p.fecha_inicio_vigencia
                                        AND (p.fecha_fin_vigencia IS NULL OR o.order_date <= p.fecha_fin_vigencia)
        LEFT JOIN gold.dim_geografia g
               ON g.market      = COALESCE(o.market,  N'Desconocido')
              AND g.region      = COALESCE(o.region,  N'Desconocido')
              AND g.country     = COALESCE(o.country, N'Desconocido')
              AND g.state       = COALESCE(o.state,   N'Desconocido')
              AND g.city        = COALESCE(o.city,    N'Desconocido')
              AND g.postal_code = COALESCE(NULLIF(TRIM(o.postal_code), N''), N'Sin código')
        LEFT JOIN gold.dim_modo_envio me ON me.ship_mode = o.ship_mode
        LEFT JOIN gold.dim_prioridad pr  ON pr.order_priority = o.order_priority
        LEFT JOIN gold.dim_tramo_descuento t
               ON t.tramo_descuento_key <> -1
              AND (   (t.codigo_tramo = N'T0' AND o.discount = 0)
                   OR (t.codigo_tramo <> N'T0' AND o.discount > t.limite_inferior AND o.discount <= t.limite_superior))
        LEFT JOIN silver.gs_returns r    ON r.order_id = o.order_id AND r.region = o.region AND r.returned = 1;

        SELECT @filas_leidas = COUNT(*), @suma_origen = CAST(SUM(sales) AS DECIMAL(18, 2)) FROM silver.gs_orders;
        SELECT @filas_cargadas = COUNT(*), @suma_destino = CAST(SUM(sales) AS DECIMAL(18, 2)) FROM gold.fact_ventas;
        EXEC etl.registrar_log N'Oro', @proc, N'gold.fact_ventas', @filas_leidas, 0, @filas_cargadas, @suma_origen, @suma_destino, @t_inicio;

        /* =====================================================================
           H2. FACT_DEVOLUCIONES (grano: pedido devuelto = order_id + region)
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        TRUNCATE TABLE gold.fact_devoluciones;

        ;WITH vp AS (
            SELECT
                v.order_id, g.region,
                MIN(v.fecha_pedido_key) AS fecha_pedido_key,
                MIN(v.cliente_key)      AS cliente_key,
                MIN(v.geografia_key)    AS geografia_key,
                COUNT(*)                AS lineas,
                SUM(v.quantity)         AS unidades,
                SUM(v.sales)            AS monto,
                SUM(v.profit)           AS ganancia,
                SUM(v.shipping_cost)    AS costo_envio,
                AVG(v.discount)         AS descuento
            FROM gold.fact_ventas v
            JOIN gold.dim_geografia g ON g.geografia_key = v.geografia_key
            GROUP BY v.order_id, g.region
        )
        INSERT INTO gold.fact_devoluciones (
            order_id, region, fecha_pedido_key, cliente_key, geografia_key, responsable_key,
            lineas_devueltas, unidades_devueltas, monto_devuelto, ganancia_revertida,
            costo_envio_perdido, descuento_promedio
        )
        SELECT
            r.order_id, r.region,
            COALESCE(vp.fecha_pedido_key, -1),
            COALESCE(vp.cliente_key, -1),
            COALESCE(vp.geografia_key, -1),
            COALESCE(dr.responsable_key, -1),
            COALESCE(vp.lineas, 0), COALESCE(vp.unidades, 0), COALESCE(vp.monto, 0),
            COALESCE(vp.ganancia, 0), COALESCE(vp.costo_envio, 0), COALESCE(vp.descuento, 0)
        FROM silver.gs_returns r
        LEFT JOIN vp ON vp.order_id = r.order_id AND vp.region = r.region
        LEFT JOIN gold.dim_responsable dr ON dr.region = r.region
        WHERE r.returned = 1;

        SELECT @filas_leidas = COUNT(*) FROM silver.gs_returns WHERE returned = 1;
        SELECT @suma_origen = CAST(COALESCE(SUM(sales), 0) AS DECIMAL(18, 2)) FROM gold.fact_ventas WHERE es_devuelto = 1;
        SELECT @filas_cargadas = COUNT(*), @suma_destino = CAST(COALESCE(SUM(monto_devuelto), 0) AS DECIMAL(18, 2))
        FROM gold.fact_devoluciones;
        EXEC etl.registrar_log N'Oro', @proc, N'gold.fact_devoluciones', @filas_leidas, 0, @filas_cargadas, @suma_origen, @suma_destino, @t_inicio;

        /* =====================================================================
           H3. FACT_ENVIOS (grano: pedido despachado = order_id + region)
               SLA cumplido si los días de envío <= SLA objetivo del modo.
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        TRUNCATE TABLE gold.fact_envios;

        ;WITH pe AS (
            SELECT
                v.order_id, g.region,
                MIN(v.fecha_pedido_key) AS fecha_pedido_key,
                MAX(v.fecha_envio_key)  AS fecha_envio_key,
                MIN(v.cliente_key)      AS cliente_key,
                MIN(v.geografia_key)    AS geografia_key,
                MAX(v.modo_envio_key)   AS modo_envio_key,
                MAX(v.prioridad_key)    AS prioridad_key,
                COUNT(*)                AS lineas,
                SUM(v.quantity)         AS unidades,
                SUM(v.sales)            AS ventas,
                SUM(v.shipping_cost)    AS costo_envio,
                MAX(v.dias_envio)       AS dias_envio,
                MAX(CAST(v.es_devuelto AS TINYINT)) AS es_devuelto
            FROM gold.fact_ventas v
            JOIN gold.dim_geografia g ON g.geografia_key = v.geografia_key
            GROUP BY v.order_id, g.region
        )
        INSERT INTO gold.fact_envios (
            order_id, region, fecha_pedido_key, fecha_envio_key, cliente_key, geografia_key,
            modo_envio_key, prioridad_key, lineas_pedido, total_unidades, ventas_pedido,
            costo_envio_total, ratio_envio_venta_pct, dias_envio, sla_dias_objetivo,
            sla_cumplido, es_devuelto
        )
        SELECT
            pe.order_id, pe.region, pe.fecha_pedido_key, pe.fecha_envio_key, pe.cliente_key,
            pe.geografia_key, pe.modo_envio_key, pe.prioridad_key, pe.lineas, pe.unidades,
            pe.ventas, pe.costo_envio,
            CASE WHEN pe.ventas = 0 THEN NULL ELSE CAST(pe.costo_envio / pe.ventas * 100.0 AS DECIMAL(12, 4)) END,
            pe.dias_envio,
            me.sla_dias_objetivo,
            CASE WHEN pe.dias_envio <= me.sla_dias_objetivo THEN 1 ELSE 0 END,
            pe.es_devuelto
        FROM pe
        JOIN gold.dim_modo_envio me ON me.modo_envio_key = pe.modo_envio_key;

        SELECT @filas_leidas = COUNT(*) FROM (SELECT DISTINCT order_id, region FROM silver.gs_orders) t;
        SELECT @suma_origen = CAST(SUM(shipping_cost) AS DECIMAL(18, 2)) FROM silver.gs_orders;
        SELECT @filas_cargadas = COUNT(*), @suma_destino = CAST(SUM(costo_envio_total) AS DECIMAL(18, 2)) FROM gold.fact_envios;
        EXEC etl.registrar_log N'Oro', @proc, N'gold.fact_envios', @filas_leidas, 0, @filas_cargadas, @suma_origen, @suma_destino, @t_inicio;

        /* =====================================================================
           H4. FACT_VENTAS_MENSUAL (snapshot periódico agregado;
               grano: mes x mercado x subcategoría x segmento)
           ===================================================================== */
        SET @t_inicio = SYSDATETIME();

        TRUNCATE TABLE gold.fact_ventas_mensual;

        INSERT INTO gold.fact_ventas_mensual (
            fecha_mes_key, mercado_key, categoria_key, segmento_key,
            lineas_venta, pedidos, unidades, ventas, ganancia, costo_envio,
            descuento_promedio, lineas_con_perdida, lineas_devueltas
        )
        SELECT
            CAST(CONVERT(CHAR(8), f.inicio_mes, 112) AS INT),
            COALESCE(dm.mercado_key, -1),
            COALESCE(dc.categoria_key, -1),
            COALESCE(ds.segmento_key, -1),
            COUNT(*),
            COUNT(DISTINCT v.order_id),
            SUM(v.quantity),
            SUM(v.sales),
            SUM(v.profit),
            SUM(v.shipping_cost),
            AVG(v.discount),
            SUM(CAST(v.es_perdida AS INT)),
            SUM(CAST(v.es_devuelto AS INT))
        FROM gold.fact_ventas v
        JOIN gold.dim_fecha f     ON f.fecha_key = v.fecha_pedido_key
        JOIN gold.dim_geografia g ON g.geografia_key = v.geografia_key
        JOIN gold.dim_producto p  ON p.producto_key = v.producto_key
        JOIN gold.dim_cliente c   ON c.cliente_key = v.cliente_key
        LEFT JOIN gold.dim_mercado dm   ON dm.market = g.market
        LEFT JOIN gold.dim_categoria dc ON dc.category = p.category AND dc.sub_category = p.sub_category
        LEFT JOIN gold.dim_segmento ds  ON ds.segment = c.segment
        WHERE f.fecha_key <> -1
        GROUP BY f.inicio_mes, COALESCE(dm.mercado_key, -1), COALESCE(dc.categoria_key, -1), COALESCE(ds.segmento_key, -1);

        SELECT @filas_leidas = COUNT(*), @suma_origen = CAST(SUM(sales) AS DECIMAL(18, 2)) FROM gold.fact_ventas;
        SELECT @filas_cargadas = SUM(lineas_venta), @suma_destino = CAST(SUM(ventas) AS DECIMAL(18, 2)) FROM gold.fact_ventas_mensual;
        EXEC etl.registrar_log N'Oro', @proc, N'gold.fact_ventas_mensual', @filas_leidas, 0, @filas_cargadas, @suma_origen, @suma_destino, @t_inicio;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO
