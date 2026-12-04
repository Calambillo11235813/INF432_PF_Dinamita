/*
===============================================================================
Script:      03_vistas_mineria.sql
Propósito:   Crea las 3 vistas analíticas en Capa Oro que consumirá Python:
             - gold.vw_serie_ventas_mensual  (D1: Prophet y ARIMA)
             - gold.vw_rfm_clientes          (D2: K-Means RFM)
             - gold.vw_pedidos_rentabilidad  (D3: Árbol de Decisión)
===============================================================================
*/
USE DW_Dinamita;
GO

/* ============================================================================
   1. D1: Serie temporal mensual de ventas (48 meses: 2012-01 a 2015-12)
   Columnas ds (DATE) e y (ventas) listas directamente para Prophet y ARIMA.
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
   2. D2: Base RFM por cliente (Recencia, Frecuencia y Monto) para K-Means
   La fecha de referencia se calcula dinámicamente como la última fecha de venta.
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
   3. D3: Detalle de líneas de pedido para predecir riesgo de pérdida (Árbol)
   Nota para Python: usar es_perdida como target; NO usar profit ni margen_pct
   como variables predictoras para evitar fuga de datos (data leakage).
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
    v.ship_mode,
    v.order_priority,
    v.sales,
    v.quantity,
    v.discount,
    v.shipping_cost,
    v.dias_envio,
    CAST(v.es_devuelto AS INT)                              AS es_devuelto,
    v.profit,
    v.margen_pct,
    CAST(v.es_perdida AS INT)                               AS es_perdida
FROM gold.fact_ventas v
INNER JOIN gold.dim_fecha f     ON f.fecha_key     = v.fecha_pedido_key
INNER JOIN gold.dim_cliente c   ON c.cliente_key   = v.cliente_key
INNER JOIN gold.dim_producto p  ON p.producto_key  = v.producto_key
INNER JOIN gold.dim_geografia g ON g.geografia_key = v.geografia_key;
GO

-- Comprobación rápida de conteos en las 3 vistas
SELECT 'vw_serie_ventas_mensual' AS vista, COUNT(*) AS filas FROM gold.vw_serie_ventas_mensual
UNION ALL
SELECT 'vw_rfm_clientes',                  COUNT(*)          FROM gold.vw_rfm_clientes
UNION ALL
SELECT 'vw_pedidos_rentabilidad',          COUNT(*)          FROM gold.vw_pedidos_rentabilidad;