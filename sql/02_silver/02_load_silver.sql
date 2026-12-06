USE DW_Dinamita;
GO

CREATE OR ALTER PROCEDURE silver.load_silver
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @inicio DATETIME2 = SYSDATETIME();
    DECLARE @cargadas_orders INT,
            @cargadas_returns INT,
            @cargadas_people INT;

    BEGIN TRY
        BEGIN TRANSACTION;

        -- La carga completa se confirma cuando terminan las tres tablas.
        TRUNCATE TABLE silver.gs_orders;
        TRUNCATE TABLE silver.gs_returns;
        TRUNCATE TABLE silver.gs_people;

        -- 1. Pedidos: limpiar textos y convertir fechas e importes.
        SELECT
            TRY_CONVERT(INT, NULLIF(TRIM(b.row_id), '')) AS row_id,
            NULLIF(TRIM(b.order_id), '') AS order_id,
            TRY_CONVERT(DATE, NULLIF(TRIM(b.order_date), ''), 103) AS order_date,
            TRY_CONVERT(DATE, NULLIF(TRIM(b.ship_date), ''), 103) AS ship_date,
            NULLIF(TRIM(b.ship_mode), '') AS ship_mode,
            NULLIF(TRIM(b.customer_id), '') AS customer_id,
            NULLIF(TRIM(b.segment), '') AS segment,
            NULLIF(TRIM(b.postal_code), '') AS postal_code,
            NULLIF(TRIM(b.city), '') AS city,
            NULLIF(TRIM(b.state), '') AS state,
            NULLIF(TRIM(b.country), '') AS country,
            NULLIF(TRIM(b.region), '') AS region,
            NULLIF(TRIM(b.market), '') AS market,
            NULLIF(TRIM(b.product_id), '') AS product_id,
            NULLIF(TRIM(b.category), '') AS category,
            NULLIF(TRIM(b.sub_category), '') AS sub_category,
            NULLIF(TRIM(b.product_name), '') AS product_name,
            TRY_CONVERT(DECIMAL(19,4),
                NULLIF(TRIM(REPLACE(REPLACE(b.sales, '$', ''), ',', '')), '')
            ) AS sales,
            TRY_CONVERT(INT, NULLIF(TRIM(b.quantity), '')) AS quantity,
            TRY_CONVERT(DECIMAL(12,6), NULLIF(TRIM(b.discount), '')) AS discount,
            TRY_CONVERT(DECIMAL(19,4),
                NULLIF(TRIM(REPLACE(REPLACE(b.profit, '$', ''), ',', '')), '')
            ) AS profit,
            TRY_CONVERT(DECIMAL(19,6),
                NULLIF(TRIM(b.shipping_cost), '')
            ) AS shipping_cost,
            NULLIF(TRIM(b.order_priority), '') AS order_priority,
            b.row_id AS clave_original,
            (SELECT b.* FOR JSON PATH, INCLUDE_NULL_VALUES,
                WITHOUT_ARRAY_WRAPPER) AS detalle_original
        INTO #orders
        FROM bronze.gs_orders AS b WITH (HOLDLOCK);

        ALTER TABLE #orders ADD motivo NVARCHAR(200) NULL;

        ;WITH revision AS (
            SELECT *,
                ROW_NUMBER() OVER (PARTITION BY row_id ORDER BY order_date, order_id, product_id) AS repeticiones
            FROM #orders
        )
        UPDATE revision
        SET motivo = CASE
            WHEN row_id IS NULL THEN N'Row ID vacío o inválido'
            WHEN repeticiones > 1 THEN N'Row ID duplicado (se conserva la primera ocurrencia)'
            WHEN order_id IS NULL THEN N'Falta el código de pedido'
            WHEN customer_id IS NULL THEN N'Falta el código de cliente'
            WHEN product_id IS NULL THEN N'Falta el código de producto'
            WHEN region IS NULL THEN N'Falta la región'
            WHEN order_date IS NULL THEN N'Fecha de pedido vacía o inválida'
            WHEN ship_date IS NULL THEN N'Fecha de envío vacía o inválida'
            WHEN ship_date < order_date THEN N'Envío anterior al pedido'
            WHEN sales IS NULL THEN N'Venta vacía o inválida'
            WHEN profit IS NULL THEN N'Ganancia vacía o inválida'
            WHEN quantity IS NULL OR quantity <= 0 THEN N'Cantidad inválida'
            WHEN discount IS NULL OR discount NOT BETWEEN 0 AND 1
                THEN N'Descuento fuera del intervalo de 0 a 1 o inválido'
            WHEN shipping_cost IS NULL OR shipping_cost < 0
                THEN N'Costo de envío inválido'
        END;

        INSERT INTO silver.gs_orders (
            row_id, order_id, order_date, ship_date, ship_mode, customer_id,
            segment, postal_code, city, state, country, region, market,
            product_id, category, sub_category, product_name,
            sales, quantity, discount, profit, shipping_cost, order_priority
        )
        SELECT
            row_id, order_id, order_date, ship_date, ship_mode, customer_id,
            segment, postal_code, city, state, country, region, market,
            product_id, category, sub_category, product_name,
            sales, quantity, discount, profit, shipping_cost, order_priority
        FROM #orders
        WHERE motivo IS NULL;

        SET @cargadas_orders = @@ROWCOUNT;

        -- 2. Devoluciones: normalizar el indicador y validar pedido + región.
        SELECT
            CASE UPPER(TRIM(b.returned))
                WHEN 'YES' THEN 1 WHEN '1' THEN 1
                WHEN 'NO'  THEN 0 WHEN '0' THEN 0
            END AS returned,
            NULLIF(TRIM(b.order_id), '') AS order_id,
            NULLIF(TRIM(b.region), '') AS region,
            (SELECT b.* FOR JSON PATH, INCLUDE_NULL_VALUES,
                WITHOUT_ARRAY_WRAPPER) AS detalle_original
        INTO #returns
        FROM bronze.gs_returns AS b WITH (HOLDLOCK);

        ALTER TABLE #returns ADD motivo NVARCHAR(200) NULL;

        ;WITH revision AS (
            SELECT *,
                ROW_NUMBER() OVER (PARTITION BY order_id, region ORDER BY returned DESC) AS repeticiones
            FROM #returns
        )
        UPDATE revision
        SET motivo = CASE
            WHEN order_id IS NULL THEN N'Falta el código de pedido'
            WHEN region IS NULL THEN N'Falta la región'
            WHEN returned IS NULL THEN N'Indicador de devolución desconocido'
            WHEN repeticiones > 1 THEN N'Pedido y región duplicados (se conserva la primera ocurrencia)'
        END;

        INSERT INTO silver.gs_returns (returned, order_id, region)
        SELECT returned, order_id, region
        FROM #returns
        WHERE motivo IS NULL;

        SET @cargadas_returns = @@ROWCOUNT;

        -- 3. Responsables: conservar el código asignado y validar la región.
        SELECT
            NULLIF(TRIM(b.person), '') AS person,
            NULLIF(TRIM(b.region), '') AS region,
            (SELECT b.* FOR JSON PATH, INCLUDE_NULL_VALUES,
                WITHOUT_ARRAY_WRAPPER) AS detalle_original
        INTO #people
        FROM bronze.gs_people AS b WITH (HOLDLOCK);

        ALTER TABLE #people ADD motivo NVARCHAR(200) NULL;

        ;WITH revision AS (
            SELECT *,
                ROW_NUMBER() OVER (PARTITION BY region ORDER BY person) AS repeticiones
            FROM #people
        )
        UPDATE revision
        SET motivo = CASE
            WHEN region IS NULL THEN N'Falta la región'
            WHEN person IS NULL THEN N'Falta el código del responsable'
            WHEN repeticiones > 1 THEN N'Región duplicada (se conserva el primer responsable)'
        END;

        INSERT INTO silver.gs_people (person, region)
        SELECT person, region
        FROM #people
        WHERE motivo IS NULL;

        SET @cargadas_people = @@ROWCOUNT;

        -- 4. Registrar cada fila rechazada con su contenido original.
        INSERT INTO etl.dwh_rejected_rows (
            fecha_rechazo, capa, tabla_origen, clave_registro,
            regla_incumplida, detalle_fila
        )
        SELECT @inicio, N'Plata', N'bronze.gs_orders', clave_original,
               motivo, detalle_original
        FROM #orders WHERE motivo IS NOT NULL
        UNION ALL
        SELECT @inicio, N'Plata', N'bronze.gs_returns', order_id,
               motivo, detalle_original
        FROM #returns WHERE motivo IS NOT NULL
        UNION ALL
        SELECT @inicio, N'Plata', N'bronze.gs_people', region,
               motivo, detalle_original
        FROM #people WHERE motivo IS NOT NULL;

        -- 5. Registrar conteos y comparar ventas de origen y destino.
        DECLARE @duracion INT = DATEDIFF(SECOND, @inicio, SYSDATETIME());

        INSERT INTO etl.dwh_load_log (
            fecha_carga, capa, proceso, tabla_destino,
            filas_leidas, filas_rechazadas, filas_cargadas,
            suma_origen, suma_destino, duracion_seg, estado
        )
        SELECT
            @inicio, N'Plata', N'silver.load_silver', N'silver.gs_orders',
            COUNT(*), COUNT(motivo), @cargadas_orders,
            SUM(sales), (SELECT SUM(sales) FROM silver.gs_orders),
            @duracion, N'OK'
        FROM #orders
        UNION ALL
        SELECT
            @inicio, N'Plata', N'silver.load_silver', N'silver.gs_returns',
            COUNT(*), COUNT(motivo), @cargadas_returns,
            NULL, NULL, @duracion, N'OK'
        FROM #returns
        UNION ALL
        SELECT
            @inicio, N'Plata', N'silver.load_silver', N'silver.gs_people',
            COUNT(*), COUNT(motivo), @cargadas_people,
            NULL, NULL, @duracion, N'OK'
        FROM #people;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO