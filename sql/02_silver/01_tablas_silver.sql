USE DW_Dinamita;
GO

IF OBJECT_ID(N'silver.gs_orders', N'U') IS NULL
BEGIN
    CREATE TABLE silver.gs_orders (
        row_id         INT            NOT NULL PRIMARY KEY,
        order_id       NVARCHAR(100)  NOT NULL,
        order_date     DATE           NOT NULL,
        ship_date      DATE           NOT NULL,
        ship_mode      NVARCHAR(100)  NULL,
        customer_id    NVARCHAR(100)  NOT NULL,
        segment        NVARCHAR(100)  NULL,
        postal_code    NVARCHAR(100)  NULL,
        city           NVARCHAR(255)  NULL,
        state          NVARCHAR(255)  NULL,
        country        NVARCHAR(255)  NULL,
        region         NVARCHAR(100)  NOT NULL,
        market         NVARCHAR(100)  NULL,
        product_id     NVARCHAR(100)  NOT NULL,
        category       NVARCHAR(100)  NULL,
        sub_category   NVARCHAR(100)  NULL,
        product_name   NVARCHAR(MAX)  NULL,
        sales          DECIMAL(19, 4) NOT NULL,
        quantity       INT            NOT NULL,
        discount       DECIMAL(12, 6) NOT NULL,
        profit         DECIMAL(19, 4) NOT NULL,
        shipping_cost  DECIMAL(19, 6) NOT NULL,
        order_priority NVARCHAR(100)  NULL
    );
END;
GO

IF OBJECT_ID(N'silver.gs_returns', N'U') IS NULL
BEGIN
    CREATE TABLE silver.gs_returns (
        returned BIT           NOT NULL,
        order_id NVARCHAR(100) NOT NULL,
        region   NVARCHAR(100) NOT NULL,
        CONSTRAINT PK_silver_gs_returns PRIMARY KEY (order_id, region)
    );
END;
GO

IF OBJECT_ID(N'silver.gs_people', N'U') IS NULL
BEGIN
    CREATE TABLE silver.gs_people (
        person NVARCHAR(100) NOT NULL,
        region NVARCHAR(100) NOT NULL PRIMARY KEY
    );
END;
GO

-- Comprobar la estructura creada en Plata
SELECT
    t.name AS tabla,
    COUNT(*) AS cantidad_columnas
FROM sys.tables AS t
JOIN sys.columns AS c ON c.object_id = t.object_id
WHERE t.schema_id = SCHEMA_ID(N'silver')
  AND t.name IN (N'gs_orders', N'gs_returns', N'gs_people')
GROUP BY t.name
ORDER BY t.name;