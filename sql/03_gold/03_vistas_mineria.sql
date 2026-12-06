/*
===============================================================================
Script:      03_vistas_mineria.sql
Propósito:   Crea las 6 vistas analíticas en Capa Oro (una por decisión D1–D6):
             - Vistas para Minería en Python:
                 1. gold.vw_serie_ventas_mensual      (D1: Prophet y ARIMA)
                 2. gold.vw_rfm_clientes              (D2: K-Means RFM)
                 3. gold.vw_pedidos_rentabilidad      (D3: Árbol de Decisión)
                 4. gold.vw_perfil_paises_pca         (D6: PCA por país + Banco Mundial)
             - Vistas Ejecutivas (SQL / Power BI):
                 5. gold.vw_resumen_devoluciones_region (D4: Postventa y devoluciones)
                 6. gold.vw_desempeno_logistica_sla     (D5: Costos de envío y SLA)
===============================================================================
*/
USE DW_Dinamita;
GO

/* ============================================================================
   1. D1 (Prophet y ARIMA): Serie temporal mensual de ventas (48 meses)
   ============================================================================ */
CREATE OR ALTER VIEW gold.vw_serie_ventas_mensual
AS
SELECT
    DATEFROMPARTS(f.anio, f.mes, 1)                         AS ds,
    f.anio,
    f.mes,
    f.anio_mes,
    CAST(SUM(v.sales) AS DECIMAL(18, 2))                    AS y,
    CAST(SUM(v.profit) AS DECIMAL(18, 2))                   AS total_profit,
    SUM(v.quantity)                                         AS total_unidades,
    COUNT(DISTINCT v.order_id)                              AS num_pedidos,
    CAST(
        (SUM(v.profit) / NULLIF(SUM(v.sales), 0)) * 100.0
        AS DECIMAL(10, 2)
    )                                                       AS margen_pct_mes
FROM gold.fact_ventas v
INNER JOIN gold.dim_fecha f
    ON f.fecha_key = v.fecha_pedido_key
GROUP BY
    f.anio,
    f.mes,
    f.anio_mes;
GO

/* ============================================================================
   2. D2 (K-Means): Base RFM por cliente (Recencia, Frecuencia y Monto)
   ============================================================================ */
CREATE OR ALTER VIEW gold.vw_rfm_clientes
AS
WITH base_cliente AS (
    SELECT
        c.cliente_key,
        c.customer_id,
        c.segment,
        MAX(f.fecha)                                        AS ultima_compra,
        COUNT(DISTINCT v.order_id)                          AS frequency_pedidos,
        CAST(SUM(v.sales) AS DECIMAL(18, 2))                AS monetary_ventas,
        CAST(SUM(v.profit) AS DECIMAL(18, 2))               AS total_profit,
        SUM(v.quantity)                                     AS total_unidades,
        CAST(AVG(v.discount) AS DECIMAL(8, 4))              AS descuento_promedio,
        CAST(
            AVG(CAST(v.es_devuelto AS FLOAT))
            AS DECIMAL(8, 4)
        )                                                   AS tasa_devolucion
    FROM gold.fact_ventas v
    INNER JOIN gold.dim_cliente c
        ON c.cliente_key = v.cliente_key
    INNER JOIN gold.dim_fecha f
        ON f.fecha_key = v.fecha_pedido_key
    GROUP BY
        c.cliente_key,
        c.customer_id,
        c.segment
)
SELECT
    cliente_key,
    customer_id,
    segment,
    DATEDIFF(DAY, ultima_compra, MAX(ultima_compra) OVER ()) AS recency_dias,
    frequency_pedidos,
    monetary_ventas,
    total_profit,
    total_unidades,
    CAST(
        monetary_ventas / NULLIF(frequency_pedidos, 0)
        AS DECIMAL(18, 2)
    )                                                        AS ticket_promedio,
    descuento_promedio,
    tasa_devolucion
FROM base_cliente;
GO

/* ============================================================================
   3. D3 (Árbol de Decisión): Riesgo de pérdida por línea de pedido
   Nota para Python: target = es_perdida; excluir profit y margen_pct como X.
   ============================================================================ */
CREATE OR ALTER VIEW gold.vw_pedidos_rentabilidad
AS
SELECT
    v.venta_key,
    v.row_id,
    v.order_id,
    f.anio,
    f.trimestre,
    f.mes,
    c.segment,
    p.category,
    p.sub_category,
    g.market,
    g.region,
    g.income_level,
    me.ship_mode,
    pr.order_priority,
    t.codigo_tramo                                          AS tramo_descuento,
    v.sales,
    v.quantity,
    v.discount,
    v.shipping_cost,
    v.dias_envio,
    CAST(v.es_devuelto AS INT)                              AS es_devuelto,
    v.profit,
    v.margen_pct,
    CAST(v.es_perdida AS INT)                               AS es_perdida,
    -- Claves sustitutas para guardar las predicciones en gold.fact_riesgo_perdida
    v.fecha_pedido_key,
    v.producto_key,
    v.geografia_key,
    v.tramo_descuento_key
FROM gold.fact_ventas v
INNER JOIN gold.dim_fecha f            ON f.fecha_key           = v.fecha_pedido_key
INNER JOIN gold.dim_cliente c          ON c.cliente_key         = v.cliente_key
INNER JOIN gold.dim_producto p         ON p.producto_key        = v.producto_key
INNER JOIN gold.dim_geografia g        ON g.geografia_key       = v.geografia_key
INNER JOIN gold.dim_modo_envio me      ON me.modo_envio_key     = v.modo_envio_key
INNER JOIN gold.dim_prioridad pr       ON pr.prioridad_key      = v.prioridad_key
INNER JOIN gold.dim_tramo_descuento t  ON t.tramo_descuento_key = v.tramo_descuento_key;
GO

/* ============================================================================
   4. D4 (Vista Ejecutiva): Devoluciones y tasa de retorno por Año y Región
   Cruza fact_envios (base total de pedidos) con fact_devoluciones.
   ============================================================================ */
CREATE OR ALTER VIEW gold.vw_resumen_devoluciones_region
AS
WITH envios_base AS (
    SELECT
        f.anio,
        g.market,
        g.region,
        g.responsable_region,
        COUNT(*)                                            AS pedidos_totales,
        SUM(e.ventas_pedido)                                AS ventas_totales
    FROM gold.fact_envios e
    INNER JOIN gold.dim_fecha f     ON f.fecha_key     = e.fecha_pedido_key
    INNER JOIN gold.dim_geografia g ON g.geografia_key = e.geografia_key
    GROUP BY f.anio, g.market, g.region, g.responsable_region
),
devol_base AS (
    SELECT
        f.anio,
        g.market,
        g.region,
        g.responsable_region,
        COUNT(*)                                            AS pedidos_devueltos,
        SUM(d.lineas_devueltas)                             AS lineas_devueltas,
        SUM(d.unidades_devueltas)                           AS unidades_devueltas,
        SUM(d.monto_devuelto)                               AS monto_devuelto,
        SUM(d.ganancia_revertida)                           AS ganancia_revertida,
        SUM(d.costo_envio_perdido)                          AS costo_envio_perdido
    FROM gold.fact_devoluciones d
    INNER JOIN gold.dim_fecha f     ON f.fecha_key     = d.fecha_pedido_key
    INNER JOIN gold.dim_geografia g ON g.geografia_key = d.geografia_key
    GROUP BY f.anio, g.market, g.region, g.responsable_region
)
SELECT
    e.anio,
    e.market,
    e.region,
    e.responsable_region,
    e.pedidos_totales,
    COALESCE(d.pedidos_devueltos, 0)                        AS pedidos_devueltos,
    CAST(
        (CAST(COALESCE(d.pedidos_devueltos, 0) AS FLOAT)
         / NULLIF(e.pedidos_totales, 0)) * 100.0
        AS DECIMAL(10, 2)
    )                                                       AS tasa_devolucion_pedidos_pct,
    CAST(e.ventas_totales AS DECIMAL(18, 2))                AS ventas_totales,
    CAST(COALESCE(d.monto_devuelto, 0) AS DECIMAL(18, 2))   AS monto_devuelto,
    CAST(
        (COALESCE(d.monto_devuelto, 0)
         / NULLIF(e.ventas_totales, 0)) * 100.0
        AS DECIMAL(10, 2)
    )                                                       AS pct_monto_devuelto,
    COALESCE(d.lineas_devueltas, 0)                         AS lineas_devueltas,
    COALESCE(d.unidades_devueltas, 0)                       AS unidades_devueltas,
    CAST(COALESCE(d.ganancia_revertida, 0) AS DECIMAL(18, 2))  AS ganancia_revertida,
    CAST(COALESCE(d.costo_envio_perdido, 0) AS DECIMAL(18, 2)) AS costo_envio_perdido
FROM envios_base e
LEFT JOIN devol_base d
    ON  d.anio               = e.anio
    AND d.market             = e.market
    AND d.region             = e.region
    AND d.responsable_region = e.responsable_region;
GO

/* ============================================================================
   5. D5 (Vista Ejecutiva): Desempeño logístico, costos de envío y SLA
   ============================================================================ */
CREATE OR ALTER VIEW gold.vw_desempeno_logistica_sla
AS
SELECT
    f.anio,
    f.trimestre,
    g.market,
    g.region,
    g.income_level,
    me.ship_mode,
    me.sla_dias_objetivo,
    pr.order_priority,
    COUNT(*)                                                               AS pedidos,
    SUM(e.total_unidades)                                                  AS total_unidades,
    CAST(SUM(e.ventas_pedido) AS DECIMAL(18, 2))                           AS ventas_totales,
    CAST(SUM(e.costo_envio_total) AS DECIMAL(18, 2))                       AS costo_envio_total,
    CAST(
        (SUM(e.costo_envio_total) / NULLIF(SUM(e.ventas_pedido), 0)) * 100.0
        AS DECIMAL(10, 2)
    )                                                                      AS ratio_envio_venta_pct,
    CAST(AVG(CAST(e.dias_envio AS FLOAT)) AS DECIMAL(8, 2))                AS dias_envio_promedio,
    SUM(CAST(e.sla_cumplido AS INT))                                       AS pedidos_sla_cumplido,
    CAST(AVG(CAST(e.sla_cumplido AS FLOAT)) * 100.0 AS DECIMAL(10, 2))     AS cumplimiento_sla_pct,
    SUM(CAST(e.es_devuelto AS INT))                                        AS pedidos_devueltos,
    CAST(AVG(CAST(e.es_devuelto AS FLOAT)) * 100.0 AS DECIMAL(10, 2))      AS tasa_devolucion_pct
FROM gold.fact_envios e
INNER JOIN gold.dim_fecha f        ON f.fecha_key       = e.fecha_pedido_key
INNER JOIN gold.dim_geografia g    ON g.geografia_key   = e.geografia_key
INNER JOIN gold.dim_modo_envio me  ON me.modo_envio_key = e.modo_envio_key
INNER JOIN gold.dim_prioridad pr   ON pr.prioridad_key  = e.prioridad_key
GROUP BY
    f.anio,
    f.trimestre,
    g.market,
    g.region,
    g.income_level,
    me.ship_mode,
    me.sla_dias_objetivo,
    pr.order_priority;
GO

/* ============================================================================
   6. D6 (PCA - Reducción de Dimensionalidad): Perfil integral de los 165 países
   Integra los 3 hechos (ventas, devoluciones, envíos) + 4ta fuente Banco Mundial.
   Grano: 1 fila por país; 10 variables numéricas sin nulos listas para StandardScaler + PCA.
   ============================================================================ */
CREATE OR ALTER VIEW gold.vw_perfil_paises_pca
AS
WITH ventas_pais AS (
    SELECT
        g.country,
        MAX(g.market)                                           AS market,
        MAX(g.iso3_code)                                        AS iso3_code,
        MAX(g.wb_region)                                        AS wb_region,
        MAX(g.income_level)                                     AS income_level,
        MAX(g.capital_city)                                     AS capital_city,
        COUNT(DISTINCT v.cliente_key)                           AS num_clientes,
        COUNT(*)                                                AS lineas_venta,
        CAST(SUM(v.sales) AS DECIMAL(18, 2))                    AS ventas_totales,
        CAST(SUM(v.profit) AS DECIMAL(18, 2))                   AS ganancia_total,
        CAST(
            COALESCE((SUM(v.profit) / NULLIF(SUM(v.sales), 0)) * 100.0, 0)
            AS DECIMAL(10, 2)
        )                                                       AS margen_pct,
        CAST(AVG(v.discount) * 100.0 AS DECIMAL(10, 2))         AS descuento_promedio_pct,
        CAST(
            AVG(CAST(v.es_perdida AS FLOAT)) * 100.0
            AS DECIMAL(10, 2)
        )                                                       AS tasa_perdida_pct
    FROM gold.fact_ventas v
    INNER JOIN gold.dim_geografia g ON g.geografia_key = v.geografia_key
    GROUP BY g.country
),
envios_pais AS (
    SELECT
        g.country,
        COUNT(*)                                                AS num_pedidos,
        CAST(SUM(e.costo_envio_total) AS DECIMAL(18, 2))        AS costo_envio_total,
        CAST(
            COALESCE((SUM(e.costo_envio_total) / NULLIF(SUM(e.ventas_pedido), 0)) * 100.0, 0)
            AS DECIMAL(10, 2)
        )                                                       AS ratio_envio_venta_pct,
        CAST(AVG(CAST(e.dias_envio AS FLOAT)) AS DECIMAL(8, 2)) AS dias_envio_promedio,
        CAST(
            AVG(CAST(e.sla_cumplido AS FLOAT)) * 100.0
            AS DECIMAL(10, 2)
        )                                                       AS cumplimiento_sla_pct
    FROM gold.fact_envios e
    INNER JOIN gold.dim_geografia g ON g.geografia_key = e.geografia_key
    GROUP BY g.country
),
devol_pais AS (
    SELECT
        g.country,
        COUNT(*)                                                AS pedidos_devueltos,
        CAST(SUM(d.monto_devuelto) AS DECIMAL(18, 2))           AS monto_devuelto
    FROM gold.fact_devoluciones d
    INNER JOIN gold.dim_geografia g ON g.geografia_key = d.geografia_key
    GROUP BY g.country
)
SELECT
    COALESCE(dp.pais_key, -1)                                   AS pais_key,
    v.country,
    v.iso3_code,
    v.market,
    v.wb_region,
    v.income_level,
    v.capital_city,
    v.num_clientes,
    COALESCE(e.num_pedidos, 0)                                  AS num_pedidos,
    -- 10 variables numéricas sin nulos para StandardScaler + PCA
    v.ventas_totales,
    v.ganancia_total,
    v.margen_pct,
    v.descuento_promedio_pct,
    v.tasa_perdida_pct,
    CAST(
        COALESCE(v.ventas_totales / NULLIF(e.num_pedidos, 0), 0)
        AS DECIMAL(18, 2)
    )                                                           AS ticket_promedio,
    CAST(
        COALESCE((CAST(d.pedidos_devueltos AS FLOAT) / NULLIF(e.num_pedidos, 0)) * 100.0, 0)
        AS DECIMAL(10, 2)
    )                                                           AS tasa_devolucion_pct,
    COALESCE(e.ratio_envio_venta_pct, 0)                        AS ratio_envio_venta_pct,
    COALESCE(e.dias_envio_promedio, 0)                          AS dias_envio_promedio,
    COALESCE(e.cumplimiento_sla_pct, 100)                       AS cumplimiento_sla_pct
FROM ventas_pais v
LEFT JOIN gold.dim_pais dp ON dp.country = v.country
LEFT JOIN envios_pais e ON e.country = v.country
LEFT JOIN devol_pais  d ON d.country = v.country;
GO

-- Comprobación rápida de conteos en las 6 vistas
SELECT '1. vw_serie_ventas_mensual'       AS vista, COUNT(*) AS filas FROM gold.vw_serie_ventas_mensual
UNION ALL
SELECT '2. vw_rfm_clientes',                        COUNT(*)          FROM gold.vw_rfm_clientes
UNION ALL
SELECT '3. vw_pedidos_rentabilidad',                COUNT(*)          FROM gold.vw_pedidos_rentabilidad
UNION ALL
SELECT '4. vw_resumen_devoluciones_region',         COUNT(*)          FROM gold.vw_resumen_devoluciones_region
UNION ALL
SELECT '5. vw_desempeno_logistica_sla',             COUNT(*)          FROM gold.vw_desempeno_logistica_sla
UNION ALL
SELECT '6. vw_perfil_paises_pca',                   COUNT(*)          FROM gold.vw_perfil_paises_pca;

-- Verificar Top 5 países y confirmar 0 nulos en la vista de PCA
SELECT TOP (5)
    country, iso3_code, income_level, num_pedidos, ventas_totales,
    margen_pct, descuento_promedio_pct, tasa_perdida_pct,
    tasa_devolucion_pct, ratio_envio_venta_pct, dias_envio_promedio
FROM gold.vw_perfil_paises_pca
ORDER BY ventas_totales DESC;