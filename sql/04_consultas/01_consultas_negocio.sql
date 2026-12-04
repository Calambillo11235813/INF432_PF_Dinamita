/*
===============================================================================
Script:      01_consultas_negocio.sql
Propósito:   8 consultas analíticas sobre la Capa Oro (DW_Dinamita) alineadas
             a las 6 decisiones del proyecto (D1–D6), con CTEs, funciones de
             ventana (LAG, DENSE_RANK, SUM OVER) y operaciones OLAP (ROLLUP, CUBE):
             Q1 (D1): Evolución mensual de ventas, acumulado anual y YoY (%)
             Q2 (D1): Perfil de estacionalidad mensual (promedio 2012–2015)
             Q3 (D2): Top 10 clientes por ventas y perfil RFM
             Q4 (D3): Impacto de tramos de descuento en margen y pérdidas
             Q5 (D3): OLAP ROLLUP de rentabilidad por Mercado > Categoría > Subcategoría
             Q6 (D4): OLAP ROLLUP de devoluciones y monto revertido por Mercado > Región
             Q7 (D5): OLAP CUBE de costos logísticos y SLA por Mercado x Modo de Envío
             Q8 (D6): Top 3 países por Nivel de Ingreso (Banco Mundial) y perfil integral
===============================================================================
*/
USE DW_Dinamita;
GO

/* ============================================================================
   Q1 (D1): Evolución mensual de ventas, acumulado anual y crecimiento YoY (%)
   ============================================================================ */
WITH ventas_mes AS (
    SELECT
        f.anio,
        f.mes,
        f.anio_mes,
        CAST(SUM(v.sales) AS DECIMAL(18, 2))  AS ventas_mes,
        CAST(SUM(v.profit) AS DECIMAL(18, 2)) AS ganancia_mes,
        COUNT(DISTINCT v.order_id)            AS pedidos_mes
    FROM gold.fact_ventas v
    INNER JOIN gold.dim_fecha f ON f.fecha_key = v.fecha_pedido_key
    GROUP BY f.anio, f.mes, f.anio_mes
)
SELECT
    anio,
    mes,
    anio_mes,
    pedidos_mes,
    ventas_mes,
    ganancia_mes,
    CAST(
        SUM(ventas_mes) OVER (PARTITION BY anio ORDER BY mes)
        AS DECIMAL(18, 2)
    ) AS ventas_acumuladas_anio,
    LAG(ventas_mes, 12) OVER (ORDER BY anio, mes) AS ventas_mismo_mes_anio_ant,
    CAST(
        ((ventas_mes - LAG(ventas_mes, 12) OVER (ORDER BY anio, mes))
         / NULLIF(LAG(ventas_mes, 12) OVER (ORDER BY anio, mes), 0)) * 100.0
        AS DECIMAL(10, 2)
    ) AS crecimiento_yoy_pct
FROM ventas_mes
ORDER BY anio, mes;
GO

/* ============================================================================
   Q2 (D1): Perfil de estacionalidad mensual (promedio histórico 2012–2015)
   ============================================================================ */
WITH resumen_mes AS (
    SELECT
        f.mes,
        f.nombre_mes,
        CAST(SUM(v.sales) / COUNT(DISTINCT f.anio) AS DECIMAL(18, 2)) AS venta_promedio_mensual,
        CAST(SUM(v.sales) AS DECIMAL(18, 2))                          AS venta_total_4_anios,
        CAST(SUM(v.profit) AS DECIMAL(18, 2))                         AS ganancia_total_4_anios
    FROM gold.fact_ventas v
    INNER JOIN gold.dim_fecha f ON f.fecha_key = v.fecha_pedido_key
    GROUP BY f.mes, f.nombre_mes
)
SELECT
    mes,
    nombre_mes,
    venta_promedio_mensual,
    venta_total_4_anios,
    ganancia_total_4_anios,
    CAST(
        (venta_total_4_anios / NULLIF(SUM(venta_total_4_anios) OVER (), 0)) * 100.0
        AS DECIMAL(10, 2)
    ) AS participacion_pct,
    DENSE_RANK() OVER (ORDER BY venta_promedio_mensual DESC) AS ranking_estacional
FROM resumen_mes
ORDER BY mes;
GO

/* ============================================================================
   Q3 (D2): Top 10 clientes por ventas con su perfil RFM y descuento promedio
   ============================================================================ */
WITH rfm_rank AS (
    SELECT
        customer_id,
        segment,
        recency_dias,
        frequency_pedidos,
        monetary_ventas,
        total_profit,
        ticket_promedio,
        CAST(descuento_promedio * 100.0 AS DECIMAL(6, 2)) AS descuento_prom_pct,
        DENSE_RANK() OVER (ORDER BY monetary_ventas DESC) AS ranking_ventas
    FROM gold.vw_rfm_clientes
)
SELECT TOP (10)
    ranking_ventas,
    customer_id,
    segment,
    recency_dias,
    frequency_pedidos,
    monetary_ventas,
    total_profit,
    ticket_promedio,
    descuento_prom_pct
FROM rfm_rank
ORDER BY ranking_ventas;
GO

/* ============================================================================
   Q4 (D3): Impacto de tramos de descuento en margen y frecuencia de pérdidas
   ============================================================================ */
WITH tramos_descuento AS (
    SELECT
        CASE
            WHEN discount = 0                         THEN N'1. Sin descuento (0%)'
            WHEN discount > 0    AND discount <= 0.10 THEN N'2. Bajo (1% - 10%)'
            WHEN discount > 0.10 AND discount <= 0.20 THEN N'3. Moderado (11% - 20%)'
            WHEN discount > 0.20 AND discount <= 0.40 THEN N'4. Alto (21% - 40%)'
            ELSE N'5. Crítico (> 40%)'
        END AS tramo_descuento,
        sales,
        profit,
        es_perdida,
        es_devuelto
    FROM gold.fact_ventas
)
SELECT
    tramo_descuento,
    COUNT(*)                                                               AS lineas_pedido,
    CAST(SUM(sales) AS DECIMAL(18, 2))                                     AS ventas_totales,
    CAST(SUM(profit) AS DECIMAL(18, 2))                                    AS ganancia_neta,
    CAST((SUM(profit) / NULLIF(SUM(sales), 0)) * 100.0 AS DECIMAL(10, 2))  AS margen_pct,
    SUM(CAST(es_perdida AS INT))                                           AS lineas_con_perdida,
    CAST(AVG(CAST(es_perdida AS FLOAT)) * 100.0 AS DECIMAL(10, 2))         AS tasa_perdida_pct,
    CAST(AVG(CAST(es_devuelto AS FLOAT)) * 100.0 AS DECIMAL(10, 2))        AS tasa_devolucion_pct
FROM tramos_descuento
GROUP BY tramo_descuento
ORDER BY tramo_descuento;
GO

/* ============================================================================
   Q5 (D3 - OLAP ROLLUP): Subtotales jerárquicos por Mercado > Categoría > Subcat.
   ============================================================================ */
SELECT
    CASE WHEN GROUPING(g.market) = 1       THEN N'TOTAL GENERAL'    ELSE g.market       END AS market,
    CASE WHEN GROUPING(p.category) = 1     THEN N'Subtotal Mercado' ELSE p.category     END AS category,
    CASE WHEN GROUPING(p.sub_category) = 1 THEN N'Subtotal Cat.'    ELSE p.sub_category END AS sub_category,
    COUNT(*)                                                                AS lineas_venta,
    CAST(SUM(v.sales) AS DECIMAL(18, 2))                                    AS ventas,
    CAST(SUM(v.profit) AS DECIMAL(18, 2))                                   AS ganancia,
    CAST((SUM(v.profit) / NULLIF(SUM(v.sales), 0)) * 100.0 AS DECIMAL(10, 2)) AS margen_pct,
    CAST(AVG(CAST(v.es_perdida AS FLOAT)) * 100.0 AS DECIMAL(10, 2))        AS tasa_perdida_pct
FROM gold.fact_ventas v
INNER JOIN gold.dim_geografia g ON g.geografia_key = v.geografia_key
INNER JOIN gold.dim_producto  p ON p.producto_key  = v.producto_key
GROUP BY ROLLUP (g.market, p.category, p.sub_category)
ORDER BY GROUPING(g.market), g.market, GROUPING(p.category), p.category, GROUPING(p.sub_category), ventas DESC;
GO

/* ============================================================================
   Q6 (D4 - OLAP ROLLUP): Impacto de devoluciones por Mercado y Región
   ============================================================================ */
SELECT
    CASE WHEN GROUPING(g.market) = 1 THEN N'TOTAL GENERAL'    ELSE g.market END AS market,
    CASE WHEN GROUPING(g.region) = 1 THEN N'Subtotal Mercado' ELSE g.region END AS region,
    CASE WHEN GROUPING(g.region) = 1 THEN N'—'                ELSE MAX(g.responsable_region) END AS responsable_region,
    COUNT(*)                                                                AS pedidos_devueltos,
    SUM(d.unidades_devueltas)                                               AS unidades_devueltas,
    CAST(SUM(d.monto_devuelto) AS DECIMAL(18, 2))                           AS monto_devuelto,
    CAST(SUM(d.ganancia_revertida) AS DECIMAL(18, 2))                       AS ganancia_revertida,
    CAST(SUM(d.costo_envio_perdido) AS DECIMAL(18, 2))                      AS costo_envio_perdido
FROM gold.fact_devoluciones d
INNER JOIN gold.dim_geografia g ON g.geografia_key = d.geografia_key
GROUP BY ROLLUP (g.market, g.region)
ORDER BY GROUPING(g.market), g.market, GROUPING(g.region), monto_devuelto DESC;
GO

/* ============================================================================
   Q7 (D5 - OLAP CUBE): Costos logísticos y cumplimiento SLA (Mercado x Ship Mode)
   ============================================================================ */
SELECT
    CASE WHEN GROUPING(g.market) = 1    THEN N'TODOS LOS MERCADOS' ELSE g.market    END AS market,
    CASE WHEN GROUPING(e.ship_mode) = 1 THEN N'TODOS LOS MODOS'    ELSE e.ship_mode END AS ship_mode,
    COUNT(*)                                                               AS pedidos,
    CAST(SUM(e.ventas_pedido) AS DECIMAL(18, 2))                           AS ventas_totales,
    CAST(SUM(e.costo_envio_total) AS DECIMAL(18, 2))                       AS costo_envio_total,
    CAST((SUM(e.costo_envio_total) / NULLIF(SUM(e.ventas_pedido), 0)) * 100.0 AS DECIMAL(10, 2)) AS ratio_envio_venta_pct,
    CAST(AVG(CAST(e.dias_envio AS FLOAT)) AS DECIMAL(8, 2))                AS dias_promedio,
    CAST(AVG(CAST(e.sla_cumplido AS FLOAT)) * 100.0 AS DECIMAL(10, 2))     AS cumplimiento_sla_pct
FROM gold.fact_envios e
INNER JOIN gold.dim_geografia g ON g.geografia_key = e.geografia_key
GROUP BY CUBE (g.market, e.ship_mode)
ORDER BY GROUPING(g.market), g.market, GROUPING(e.ship_mode), pedidos DESC;
GO

/* ============================================================================
   Q8 (D6 - Ventana + 4ta fuente Banco Mundial): Top 3 países por Nivel de Ingreso
   ============================================================================ */
WITH paises_rank AS (
    SELECT
        income_level,
        country,
        iso3_code,
        market,
        num_pedidos,
        ventas_totales,
        ganancia_total,
        margen_pct,
        descuento_promedio_pct,
        tasa_perdida_pct,
        tasa_devolucion_pct,
        ratio_envio_venta_pct,
        CAST(
            (ventas_totales / NULLIF(SUM(ventas_totales) OVER (PARTITION BY income_level), 0)) * 100.0
            AS DECIMAL(10, 2)
        ) AS participacion_en_grupo_pct,
        DENSE_RANK() OVER (PARTITION BY income_level ORDER BY ventas_totales DESC) AS rank_en_grupo
    FROM gold.vw_perfil_paises_pca
)
SELECT
    income_level,
    rank_en_grupo,
    country,
    iso3_code,
    market,
    num_pedidos,
    ventas_totales,
    participacion_en_grupo_pct,
    margen_pct,
    descuento_promedio_pct,
    tasa_perdida_pct,
    tasa_devolucion_pct,
    ratio_envio_venta_pct
FROM paises_rank
WHERE rank_en_grupo <= 3
ORDER BY income_level, rank_en_grupo;
GO