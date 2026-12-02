USE DW_Dinamita;
GO

-- BLOQUE 1. Filas cargadas en Bronce y registros de la bitácora
-- Produce dos cuadrículas.

SELECT N'bronze.gs_orders' AS tabla, COUNT(*) AS filas_en_tabla
FROM bronze.gs_orders
UNION ALL
SELECT N'bronze.gs_returns', COUNT(*)
FROM bronze.gs_returns
UNION ALL
SELECT N'bronze.gs_people', COUNT(*)
FROM bronze.gs_people;

SELECT TOP (3)
    log_id,
    tabla_destino,
    filas_cargadas,
    estado
FROM etl.dwh_load_log
WHERE proceso = N'bronze.load_bronze'
ORDER BY log_id DESC;
GO


-- BLOQUE 2. Muestra de fechas e importes originales en Bronce

SELECT TOP (10)
    row_id,
    order_id,
    order_date,
    ship_date,
    sales,
    quantity,
    discount,
    profit,
    shipping_cost
FROM bronze.gs_orders
ORDER BY TRY_CONVERT(INT, row_id);
GO


-- BLOQUE 3. Calidad de los identificadores y fechas de pedido y envío

WITH perfil AS (
    SELECT
        TRY_CONVERT(INT, NULLIF(TRIM(row_id), '')) AS id_linea,
        TRY_CONVERT(DATE, NULLIF(TRIM(order_date), ''), 103) AS fecha_pedido,
        TRY_CONVERT(DATE, NULLIF(TRIM(ship_date), ''), 103) AS fecha_envio
    FROM bronze.gs_orders
)
SELECT
    COUNT(*) AS total_filas,
    COUNT(*) - COUNT(id_linea) AS id_vacio_o_invalido,
    COUNT(id_linea) - COUNT(DISTINCT id_linea) AS repeticiones_id,
    COUNT(*) - COUNT(fecha_pedido) AS fecha_pedido_vacia_o_invalida,
    COUNT(*) - COUNT(fecha_envio) AS fecha_envio_vacia_o_invalida,
    SUM(CASE WHEN fecha_envio < fecha_pedido THEN 1 ELSE 0 END)
        AS envios_antes_del_pedido
FROM perfil;
GO


-- BLOQUE 4. Conversión de campos numéricos y suma de ventas en Bronce

WITH importes AS (
    SELECT
        TRY_CONVERT(DECIMAL(19, 4),
            NULLIF(TRIM(REPLACE(REPLACE(sales, '$', ''), ',', '')), '')
        ) AS venta,
        TRY_CONVERT(DECIMAL(19, 4),
            NULLIF(TRIM(REPLACE(REPLACE(profit, '$', ''), ',', '')), '')
        ) AS ganancia,
        TRY_CONVERT(INT, NULLIF(TRIM(quantity), '')) AS cantidad,
        TRY_CONVERT(DECIMAL(12, 6), NULLIF(TRIM(discount), '')) AS descuento,
        TRY_CONVERT(DECIMAL(19, 6), NULLIF(TRIM(shipping_cost), '')) AS costo_envio
    FROM bronze.gs_orders
)
SELECT
    COUNT(*) AS filas_revisadas,
    COUNT(*) - COUNT(venta) AS ventas_vacias_o_invalidas,
    COUNT(*) - COUNT(ganancia) AS ganancias_vacias_o_invalidas,
    COUNT(*) - COUNT(cantidad) AS cantidades_vacias_o_invalidas,
    COUNT(*) - COUNT(descuento) AS descuentos_vacios_o_invalidos,
    COUNT(*) - COUNT(costo_envio) AS costos_envio_vacios_o_invalidos,
    SUM(venta) AS suma_ventas_convertibles
FROM importes;
GO


-- BLOQUE 5. Duplicados en devoluciones y responsables por región
-- Produce dos cuadrículas. Cada una muestra solo los grupos repetidos.

SELECT
    TRIM(order_id) AS pedido,
    TRIM(region) AS region,
    COUNT(*) AS cantidad_filas
FROM bronze.gs_returns
GROUP BY TRIM(order_id), TRIM(region)
HAVING COUNT(*) > 1;

SELECT
    TRIM(region) AS region,
    COUNT(*) AS cantidad_filas,
    COUNT(DISTINCT TRIM(person)) AS responsables_distintos
FROM bronze.gs_people
GROUP BY TRIM(region)
HAVING COUNT(*) > 1;
GO


-- BLOQUE 6. Conciliación registrada en la última carga de Plata

SELECT TOP (3)
    tabla_destino,
    filas_leidas,
    filas_cargadas,
    filas_rechazadas,
    filas_leidas - filas_cargadas - filas_rechazadas AS filas_sin_explicar,
    suma_origen,
    suma_destino,
    diferencia,
    estado
FROM etl.dwh_load_log
WHERE proceso = N'silver.load_silver'
ORDER BY log_id DESC;
GO