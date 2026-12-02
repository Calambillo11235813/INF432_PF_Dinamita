USE DW_Dinamita;
GO

-- Columnas en el mismo orden que orders.csv
IF OBJECT_ID(N'bronze.gs_orders', N'U') IS NULL
BEGIN
    CREATE TABLE bronze.gs_orders (
        row_id         NVARCHAR(100)  NULL,
        order_id       NVARCHAR(100)  NULL,
        order_date     NVARCHAR(100)  NULL,
        ship_date      NVARCHAR(100)  NULL,
        ship_mode      NVARCHAR(100)  NULL,
        customer_id    NVARCHAR(100)  NULL,
        segment        NVARCHAR(100)  NULL,
        postal_code    NVARCHAR(100)  NULL,
        city           NVARCHAR(255)  NULL,
        state          NVARCHAR(255)  NULL,
        country        NVARCHAR(255)  NULL,
        region         NVARCHAR(100)  NULL,
        market         NVARCHAR(100)  NULL,
        product_id     NVARCHAR(100)  NULL,
        category       NVARCHAR(100)  NULL,
        sub_category   NVARCHAR(100)  NULL,
        product_name   NVARCHAR(MAX)  NULL,
        sales          NVARCHAR(100)  NULL,
        quantity       NVARCHAR(100)  NULL,
        discount       NVARCHAR(100)  NULL,
        profit         NVARCHAR(100)  NULL,
        shipping_cost  NVARCHAR(100)  NULL,
        order_priority NVARCHAR(100)  NULL
    );
END;
GO

-- Columnas en el mismo orden que returns.csv
IF OBJECT_ID(N'bronze.gs_returns', N'U') IS NULL
BEGIN
    CREATE TABLE bronze.gs_returns (
        returned NVARCHAR(100) NULL,
        order_id NVARCHAR(100) NULL,
        region   NVARCHAR(100) NULL
    );
END;
GO

-- Columnas en el mismo orden que people.csv
IF OBJECT_ID(N'bronze.gs_people', N'U') IS NULL
BEGIN
    CREATE TABLE bronze.gs_people (
        person NVARCHAR(100) NULL,
        region NVARCHAR(100) NULL
    );
END;
GO

-- Verificar cuántas columnas tiene cada tabla creada
SELECT
    t.name AS tabla,
    COUNT(*) AS cantidad_columnas
FROM sys.tables AS t
JOIN sys.columns AS c ON c.object_id = t.object_id
WHERE t.schema_id = SCHEMA_ID(N'bronze')
  AND t.name IN (N'gs_orders', N'gs_returns', N'gs_people')
GROUP BY t.name
ORDER BY t.name;