/*
===============================================================================
Script:      01_consultas_negocio.sql
Propósito:   11 consultas analíticas sobre la Capa Oro (DW_Dinamita) alineadas
             a las 6 decisiones del proyecto (D1–D6), con CTEs, funciones de
             ventana (LAG, RANK, DENSE_RANK, ROW_NUMBER, SUM/MAX OVER) y operaciones OLAP
             (ROLLUP, CUBE, GROUPING SETS):
             Q1 (D1): Evolución mensual de ventas, acumulado anual y YoY (%)
             Q2 (D1): Perfil de estacionalidad mensual (promedio 2012–2015)
             Q3 (D2): Top 10 clientes por ventas y perfil RFM
             Q4 (D3): Impacto de tramos de descuento en margen y pérdidas
             Q5 (D3): OLAP ROLLUP de rentabilidad por Mercado > Categoría > Subcategoría
             Q6 (D4): OLAP ROLLUP de devoluciones y monto revertido por Mercado > Región
             Q7 (D5): OLAP CUBE de costos logísticos y SLA por Mercado x Modo de Envío
             Q8 (D6): Top 3 países por Nivel de Ingreso (Banco Mundial) y perfil integral
             Q9 (D1/D2): OLAP GROUPING SETS de ventas por año x mercado / segmento + participación y crecimiento
             Q10 (D2): ROLLUP de segmentos RFM (K-Means, guardados en Oro) por mercado + ranking
             Q11 (D1): Comparación de modelos de pronóstico guardados en Oro (MAPE y ranking)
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
        t.orden,
        t.tramo AS tramo_descuento,
        v.sales,
        v.profit,
        v.es_perdida,
        v.es_devuelto
    FROM gold.fact_ventas v
    INNER JOIN gold.dim_tramo_descuento t ON t.tramo_descuento_key = v.tramo_descuento_key
)
SELECT
    orden,
    tramo_descuento,
    COUNT(*)                                                               AS lineas_pedido,
    CAST(SUM(sales) AS DECIMAL(18, 2))                                     AS ventas_totales,
    CAST(SUM(profit) AS DECIMAL(18, 2))                                    AS ganancia_neta,
    CAST((SUM(profit) / NULLIF(SUM(sales), 0)) * 100.0 AS DECIMAL(10, 2))  AS margen_pct,
    SUM(CAST(es_perdida AS INT))                                           AS lineas_con_perdida,
    CAST(AVG(CAST(es_perdida AS FLOAT)) * 100.0 AS DECIMAL(10, 2))         AS tasa_perdida_pct,
    CAST(AVG(CAST(es_devuelto AS FLOAT)) * 100.0 AS DECIMAL(10, 2))        AS tasa_devolucion_pct
FROM tramos_descuento
GROUP BY orden, tramo_descuento
ORDER BY orden;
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
    CASE WHEN GROUPING(me.ship_mode) = 1 THEN N'TODOS LOS MODOS'   ELSE me.ship_mode END AS ship_mode,
    COUNT(*)                                                               AS pedidos,
    CAST(SUM(e.ventas_pedido) AS DECIMAL(18, 2))                           AS ventas_totales,
    CAST(SUM(e.costo_envio_total) AS DECIMAL(18, 2))                       AS costo_envio_total,
    CAST((SUM(e.costo_envio_total) / NULLIF(SUM(e.ventas_pedido), 0)) * 100.0 AS DECIMAL(10, 2)) AS ratio_envio_venta_pct,
    CAST(AVG(CAST(e.dias_envio AS FLOAT)) AS DECIMAL(8, 2))                AS dias_promedio,
    CAST(AVG(CAST(e.sla_cumplido AS FLOAT)) * 100.0 AS DECIMAL(10, 2))     AS cumplimiento_sla_pct
FROM gold.fact_envios e
INNER JOIN gold.dim_geografia g    ON g.geografia_key   = e.geografia_key
INNER JOIN gold.dim_modo_envio me  ON me.modo_envio_key = e.modo_envio_key
GROUP BY CUBE (g.market, me.ship_mode)
ORDER BY GROUPING(g.market), g.market, GROUPING(me.ship_mode), pedidos DESC;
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

/* ============================================================================
   Q9 (D1/D2 - OLAP GROUPING SETS + ventana): Ventas por año, mercado y segmento
   sobre el snapshot mensual, con subtotales por año+mercado, por año+segmento y
   por año, y participación de cada fila dentro de su año.
   ============================================================================ */
WITH base AS (
    SELECT
        f.anio,
        CASE WHEN GROUPING(m.mercado_es)  = 1 THEN N'(Todos)' ELSE m.mercado_es  END AS mercado,
        CASE WHEN GROUPING(s.segmento_es) = 1 THEN N'(Todos)' ELSE s.segmento_es END AS segmento,
        GROUPING(m.mercado_es) + GROUPING(s.segmento_es)                           AS nivel_subtotal,
        CAST(SUM(vm.ventas)   AS DECIMAL(18, 2))                                   AS ventas,
        CAST(SUM(vm.ganancia) AS DECIMAL(18, 2))                                   AS ganancia
    FROM gold.fact_ventas_mensual vm
    INNER JOIN gold.dim_fecha    f ON f.fecha_key    = vm.fecha_mes_key
    INNER JOIN gold.dim_mercado  m ON m.mercado_key  = vm.mercado_key
    INNER JOIN gold.dim_segmento s ON s.segmento_key = vm.segmento_key
    GROUP BY GROUPING SETS (
        (f.anio, m.mercado_es),
        (f.anio, s.segmento_es),
        (f.anio)
    )
)
SELECT
    anio,
    mercado,
    segmento,
    nivel_subtotal,
    ventas,
    ganancia,
    CAST(ganancia / NULLIF(ventas, 0) * 100.0 AS DECIMAL(10, 2)) AS margen_pct,
    CAST(ventas / NULLIF(MAX(CASE WHEN nivel_subtotal = 2 THEN ventas END) OVER (PARTITION BY anio), 0) * 100.0
         AS DECIMAL(10, 2))                                       AS participacion_en_anio_pct,
    CAST((ventas - LAG(ventas) OVER (PARTITION BY mercado, segmento ORDER BY anio))
         / NULLIF(LAG(ventas) OVER (PARTITION BY mercado, segmento ORDER BY anio), 0) * 100.0
         AS DECIMAL(10, 2))                                       AS crecimiento_anual_pct
FROM base
ORDER BY anio, nivel_subtotal DESC, ventas DESC;
GO

/* ============================================================================
   Q10 (D2 - resultados de minería guardados en Oro, ROLLUP + ventana):
   Segmentos RFM (K-Means) por mercado, con subtotal por segmento y total, y
   ranking de mercados dentro de cada segmento.
   Requiere haber ejecutado mineria/03_kmeans_clientes.ipynb.
   ============================================================================ */
WITH cliente_mercado AS (
    -- mercado principal de cada cliente (donde más compró)
    SELECT cliente_key, market
    FROM (
        SELECT v.cliente_key, g.market,
               ROW_NUMBER() OVER (PARTITION BY v.cliente_key ORDER BY SUM(v.sales) DESC) AS rn
        FROM gold.fact_ventas v
        INNER JOIN gold.dim_geografia g ON g.geografia_key = v.geografia_key
        GROUP BY v.cliente_key, g.market
    ) x
    WHERE rn = 1
),
resumen AS (
    SELECT
        CASE WHEN GROUPING(s.nombre_segmento) = 1 THEN N'TOTAL'           ELSE s.nombre_segmento END AS segmento_rfm,
        CASE WHEN GROUPING(cm.market)         = 1 THEN N'Subtotal segmento' ELSE cm.market       END AS mercado,
        GROUPING(s.nombre_segmento) + GROUPING(cm.market)                                            AS nivel,
        COUNT(*)                                                                                     AS clientes,
        CAST(SUM(fs.monetary_ventas) AS DECIMAL(18, 2))                                              AS ventas,
        CAST(SUM(fs.ganancia_total)  AS DECIMAL(18, 2))                                              AS ganancia,
        CAST(AVG(CAST(fs.frequency_pedidos AS FLOAT)) AS DECIMAL(6, 2))                              AS frecuencia_media
    FROM gold.fact_segmentos_clientes fs
    INNER JOIN gold.dim_segmento_rfm s ON s.segmento_rfm_key = fs.segmento_rfm_key
    INNER JOIN gold.dim_modelo_ml   mo ON mo.modelo_key      = fs.modelo_key AND mo.codigo_modelo = N'KMEANS_RFM'
    INNER JOIN cliente_mercado      cm ON cm.cliente_key     = fs.cliente_key
    GROUP BY ROLLUP (s.nombre_segmento, cm.market)
)
SELECT
    segmento_rfm,
    mercado,
    clientes,
    ventas,
    ganancia,
    frecuencia_media,
    CASE WHEN nivel = 0
         THEN RANK() OVER (PARTITION BY segmento_rfm, nivel ORDER BY ventas DESC) END AS ranking_mercado_en_segmento,
    CAST(ventas / NULLIF(SUM(CASE WHEN nivel = 0 THEN ventas END) OVER (), 0) * 100.0 AS DECIMAL(10, 2)) AS pct_ventas_totales
FROM resumen
ORDER BY CASE WHEN nivel = 2 THEN 0 ELSE 1 END, segmento_rfm, nivel DESC, ventas DESC;
GO

/* ============================================================================
   Q11 (D1 - comparación de modelos guardados en Oro, ventana):
   Error de cada modelo de pronóstico en 2015 y ranking por MAPE.
   Requiere haber ejecutado mineria/01_prophet.ipynb y 02_arima_y_comparacion.ipynb.
   ============================================================================ */
SELECT
    m.nombre_modelo,
    m.es_modelo_elegido,
    CAST(SUM(p.venta_real)         AS DECIMAL(18, 2)) AS venta_real_2015,
    CAST(SUM(p.venta_pronosticada) AS DECIMAL(18, 2)) AS venta_pronosticada_2015,
    CAST(AVG(p.error_absoluto)     AS DECIMAL(18, 2)) AS mae,
    CAST(AVG(p.error_absoluto / NULLIF(p.venta_real, 0)) * 100.0 AS DECIMAL(10, 2)) AS mape_pct,
    RANK() OVER (ORDER BY AVG(p.error_absoluto / NULLIF(p.venta_real, 0))) AS ranking_mape
FROM gold.fact_pronostico_ventas p
INNER JOIN gold.dim_modelo_ml m ON m.modelo_key = p.modelo_key
WHERE p.tipo_periodo = N'Prueba'
GROUP BY m.nombre_modelo, m.es_modelo_elegido
ORDER BY ranking_mape;
GO