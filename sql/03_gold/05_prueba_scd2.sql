/*
===============================================================================
Script:      05_prueba_scd2.sql
Propósito:   Demuestra el SCD Tipo 2 de gold.dim_producto sin alterar la base:
             1. Muestra la versión vigente de un producto.
             2. Dentro de una transacción, simula en Plata un cambio de
                subcategoría y ejecuta gold.load_gold.
             3. Muestra las dos versiones (la anterior cerrada con fecha de fin
                y es_vigente = 0, la nueva abierta desde hoy) y comprueba que
                las ventas históricas siguen apuntando a la versión vigente en
                la fecha del pedido.
             4. ROLLBACK: la base queda exactamente como estaba.
Uso:         Ejecutar después de sql/ejecutar_todo.sql (no forma parte de la
             carga completa).
===============================================================================
*/
USE DW_Dinamita;
GO

SET NOCOUNT ON;
DECLARE @p NVARCHAR(50) = (SELECT TOP 1 product_id FROM silver.gs_orders
                           WHERE sub_category = N'Chairs' ORDER BY row_id);

SELECT N'antes' AS momento, producto_key, product_id, product_name, sub_category,
       fecha_inicio_vigencia, fecha_fin_vigencia, es_vigente
FROM gold.dim_producto WHERE product_id = @p;

BEGIN TRANSACTION;

    -- Cambio simulado en el origen: el producto se reclasifica de subcategoría.
    UPDATE silver.gs_orders SET sub_category = N'Furnishings' WHERE product_id = @p;

    EXEC gold.load_gold;

    SELECT N'después' AS momento, producto_key, product_id, product_name, sub_category,
           fecha_inicio_vigencia, fecha_fin_vigencia, es_vigente
    FROM gold.dim_producto WHERE product_id = @p;

    -- Las ventas de 2012-2015 deben seguir en la versión anterior (subcategoría Chairs).
    SELECT N'ventas por versión' AS chequeo, d.producto_key, d.sub_category, COUNT(*) AS lineas
    FROM gold.fact_ventas v
    JOIN gold.dim_producto d ON d.producto_key = v.producto_key
    WHERE d.product_id = @p
    GROUP BY d.producto_key, d.sub_category;

ROLLBACK TRANSACTION;

SELECT N'tras ROLLBACK' AS momento, COUNT(*) AS versiones
FROM gold.dim_producto WHERE product_id = @p;
GO
