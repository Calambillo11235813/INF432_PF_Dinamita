/*
===============================================================================
Script:      01_consultas_negocio.sql
Propósito:   5 consultas analíticas de negocio sobre la Capa Oro (DW_Dinamita)
             alineadas a las 3 decisiones del proyecto:
             Q1. Evolución anual/mensual de ventas y crecimiento YoY (D1)
             Q2. Estacionalidad mensual promedio y participación anual (D1)
             Q3. Desempeño por segmento y Top 10 clientes por ventas (D2)
             Q4. Impacto de rangos de descuento en rentabilidad y pérdidas (D3)
             Q5. Ranking de rentabilidad y tasa de devolución por mercado y
                 categoría (D3)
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
   Q3 (D2): Top 10 clientes por ventas con su participación y perfil RFM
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
            WHEN discount = 0                 THEN N'1. Sin descuento (0%)'
            WHEN discount > 0 AND discount <= 0.10 THEN N'2. Bajo (1% - 10%)'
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
   Q5 (D3): Rentabilidad, pérdidas y devoluciones por Mercado y Categoría
   ============================================================================ */
SELECT
    g.market,
    p.category,
    COUNT(DISTINCT v.order_id)                                             AS pedidos,
    CAST(SUM(v.sales) AS DECIMAL(18, 2))                                   AS ventas,
    CAST(SUM(v.profit) AS DECIMAL(18, 2))                                  AS ganancia,
    CAST((SUM(v.profit) / NULLIF(SUM(v.sales), 0)) * 100.0 AS DECIMAL(10, 2)) AS margen_pct,
    CAST(AVG(v.discount) * 100.0 AS DECIMAL(10, 2))                        AS descuento_prom_pct,
    CAST(AVG(CAST(v.es_perdida AS FLOAT)) * 100.0 AS DECIMAL(10, 2))       AS tasa_perdida_pct,
    CAST(AVG(CAST(v.es_devuelto AS FLOAT)) * 100.0 AS DECIMAL(10, 2))      AS tasa_devolucion_pct,
    DENSE_RANK() OVER (PARTITION BY g.market ORDER BY SUM(v.profit) DESC)  AS rank_ganancia_mercado
FROM gold.fact_ventas v
INNER JOIN gold.dim_geografia g ON g.geografia_key = v.geografia_key
INNER JOIN gold.dim_producto  p ON p.producto_key  = v.producto_key
GROUP BY g.market, p.category
ORDER BY g.market, rank_ganancia_mercado;
GO


/* ============================================================================
   Q6 (OLAP ROLLUP): Subtotales jerárquicos de ventas y ganancia por
   Mercado -> Categoría -> Subcategoría (con total general)
   ============================================================================ */
SELECT
    COALESCE(g.market, N'TOTAL GENERAL')       AS market,
    COALESCE(p.category, N'Subtotal Mercado')  AS category,
    COALESCE(p.sub_category, N'Subtotal Cat.') AS sub_category,
    COUNT(*)                                   AS lineas,
    CAST(SUM(v.sales) AS DECIMAL(18, 2))       AS ventas,
    CAST(SUM(v.profit) AS DECIMAL(18, 2))      AS ganancia,
    CAST((SUM(v.profit) / NULLIF(SUM(v.sales), 0)) * 100.0 AS DECIMAL(10, 2)) AS margen_pct
FROM gold.fact_ventas v
INNER JOIN gold.dim_geografia g ON g.geografia_key = v.geografia_key
INNER JOIN gold.dim_producto  p ON p.producto_key  = v.producto_key
GROUP BY ROLLUP (g.market, p.category, p.sub_category);
GO