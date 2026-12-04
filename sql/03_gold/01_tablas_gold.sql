/*
===============================================================================
Script:      01_tablas_gold.sql
Propósito:   Crea el modelo dimensional físico (esquema constelación) en Oro:
             - 4 dimensiones conformadas: dim_fecha, dim_cliente (SCD1),
               dim_producto (SCD2), dim_geografia (SCD1 + gs_people + Banco Mundial)
             - 3 tablas de hechos:
                 * fact_ventas        (grano: línea de pedido - row_id)
                 * fact_devoluciones  (grano: pedido devuelto - order_id, region)
                 * fact_envios        (grano: despacho/pedido - order_id, region)
===============================================================================
*/
USE DW_Dinamita;
GO

-- Eliminar primero las tablas de hechos por integridad referencial
IF OBJECT_ID(N'gold.fact_devoluciones', N'U') IS NOT NULL DROP TABLE gold.fact_devoluciones;
IF OBJECT_ID(N'gold.fact_envios',       N'U') IS NOT NULL DROP TABLE gold.fact_envios;
IF OBJECT_ID(N'gold.fact_ventas',       N'U') IS NOT NULL DROP TABLE gold.fact_ventas;
IF OBJECT_ID(N'gold.dim_fecha',         N'U') IS NOT NULL DROP TABLE gold.dim_fecha;
IF OBJECT_ID(N'gold.dim_cliente',       N'U') IS NOT NULL DROP TABLE gold.dim_cliente;
IF OBJECT_ID(N'gold.dim_producto',      N'U') IS NOT NULL DROP TABLE gold.dim_producto;
IF OBJECT_ID(N'gold.dim_geografia',     N'U') IS NOT NULL DROP TABLE gold.dim_geografia;
GO

-- 1. Dimensión Fecha (clave sustituta AAAAMMDD; -1 = Desconocido)
CREATE TABLE gold.dim_fecha (
    fecha_key        INT          NOT NULL CONSTRAINT PK_gold_dim_fecha PRIMARY KEY,
    fecha            DATE         NULL,
    anio             SMALLINT     NOT NULL,
    trimestre        TINYINT      NOT NULL,
    nombre_trimestre NVARCHAR(10) NOT NULL,
    mes              TINYINT      NOT NULL,
    nombre_mes       NVARCHAR(20) NOT NULL,
    anio_mes         CHAR(7)      NOT NULL,
    dia              TINYINT      NOT NULL,
    dia_semana       TINYINT      NOT NULL,
    nombre_dia       NVARCHAR(20) NOT NULL,
    es_fin_semana    BIT          NOT NULL
);
GO

-- 2. Dimensión Cliente (SCD Tipo 1; -1 = Desconocido)
CREATE TABLE gold.dim_cliente (
    cliente_key         INT           IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_dim_cliente PRIMARY KEY,
    customer_id         NVARCHAR(100) NOT NULL,
    segment             NVARCHAR(100) NOT NULL,
    fecha_carga         DATETIME2     NOT NULL DEFAULT SYSDATETIME(),
    fecha_actualizacion DATETIME2     NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_dim_cliente_nk UNIQUE (customer_id)
);
GO

-- 3. Dimensión Producto (SCD Tipo 2; -1 = Desconocido)
CREATE TABLE gold.dim_producto (
    producto_key          INT           IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_dim_producto PRIMARY KEY,
    product_id            NVARCHAR(100) NOT NULL,
    product_name          NVARCHAR(500) NOT NULL,
    category              NVARCHAR(100) NOT NULL,
    sub_category          NVARCHAR(100) NOT NULL,
    fecha_inicio_vigencia DATE          NOT NULL,
    fecha_fin_vigencia    DATE          NULL,
    es_vigente            BIT           NOT NULL DEFAULT 1,
    fecha_carga           DATETIME2     NOT NULL DEFAULT SYSDATETIME()
);
GO
CREATE INDEX IX_gold_dim_producto_nk_vigente
    ON gold.dim_producto (product_id, es_vigente);
GO

-- 4. Dimensión Geografía (SCD Tipo 1; integra gs_orders + gs_people + wb_countries)
CREATE TABLE gold.dim_geografia (
    geografia_key       INT           IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_dim_geografia PRIMARY KEY,
    market              NVARCHAR(100) NOT NULL,
    region              NVARCHAR(100) NOT NULL,
    country             NVARCHAR(255) NOT NULL,
    state               NVARCHAR(255) NOT NULL,
    city                NVARCHAR(255) NOT NULL,
    postal_code         NVARCHAR(100) NOT NULL,
    responsable_region  NVARCHAR(100) NOT NULL,
    iso3_code           CHAR(3)       NOT NULL,
    wb_region           NVARCHAR(255) NOT NULL,
    income_level        NVARCHAR(255) NOT NULL,
    capital_city        NVARCHAR(255) NOT NULL,
    fecha_carga         DATETIME2     NOT NULL DEFAULT SYSDATETIME(),
    fecha_actualizacion DATETIME2     NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_dim_geografia_nk UNIQUE (market, region, country, state, city, postal_code)
);
GO

-- 5. Hecho 1: Ventas (grano: 1 fila por línea de pedido / row_id)
CREATE TABLE gold.fact_ventas (
    venta_key        BIGINT         IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_fact_ventas PRIMARY KEY,
    row_id           INT            NOT NULL,
    order_id         NVARCHAR(100)  NOT NULL,
    fecha_pedido_key INT            NOT NULL,
    fecha_envio_key  INT            NOT NULL,
    cliente_key      INT            NOT NULL,
    producto_key     INT            NOT NULL,
    geografia_key    INT            NOT NULL,
    ship_mode        NVARCHAR(100)  NOT NULL,
    order_priority   NVARCHAR(100)  NOT NULL,
    sales            DECIMAL(19, 4) NOT NULL,
    quantity         INT            NOT NULL,
    discount         DECIMAL(12, 6) NOT NULL,
    profit           DECIMAL(19, 4) NOT NULL,
    shipping_cost    DECIMAL(19, 6) NOT NULL,
    dias_envio       INT            NOT NULL,
    margen_pct       DECIMAL(12, 4) NULL,
    es_devuelto      BIT            NOT NULL,
    es_perdida       BIT            NOT NULL,
    fecha_carga      DATETIME2      NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_fact_ventas_row_id UNIQUE (row_id),
    CONSTRAINT FK_fact_ventas_fecha_pedido FOREIGN KEY (fecha_pedido_key) REFERENCES gold.dim_fecha (fecha_key),
    CONSTRAINT FK_fact_ventas_fecha_envio  FOREIGN KEY (fecha_envio_key)  REFERENCES gold.dim_fecha (fecha_key),
    CONSTRAINT FK_fact_ventas_cliente      FOREIGN KEY (cliente_key)      REFERENCES gold.dim_cliente (cliente_key),
    CONSTRAINT FK_fact_ventas_producto     FOREIGN KEY (producto_key)     REFERENCES gold.dim_producto (producto_key),
    CONSTRAINT FK_fact_ventas_geografia    FOREIGN KEY (geografia_key)    REFERENCES gold.dim_geografia (geografia_key)
);
GO

-- 6. Hecho 2: Devoluciones (grano: 1 fila por pedido devuelto / order_id, region)
CREATE TABLE gold.fact_devoluciones (
    devolucion_key      BIGINT         IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_fact_devoluciones PRIMARY KEY,
    order_id            NVARCHAR(100)  NOT NULL,
    region              NVARCHAR(100)  NOT NULL,
    fecha_pedido_key    INT            NOT NULL,
    cliente_key         INT            NOT NULL,
    geografia_key       INT            NOT NULL,
    lineas_devueltas    INT            NOT NULL,
    unidades_devueltas  INT            NOT NULL,
    monto_devuelto      DECIMAL(19, 4) NOT NULL,
    ganancia_revertida  DECIMAL(19, 4) NOT NULL,
    costo_envio_perdido DECIMAL(19, 6) NOT NULL,
    descuento_promedio  DECIMAL(12, 6) NOT NULL,
    fecha_carga         DATETIME2      NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_fact_devoluciones_nk UNIQUE (order_id, region),
    CONSTRAINT FK_fact_devol_fecha_pedido FOREIGN KEY (fecha_pedido_key) REFERENCES gold.dim_fecha (fecha_key),
    CONSTRAINT FK_fact_devol_cliente      FOREIGN KEY (cliente_key)      REFERENCES gold.dim_cliente (cliente_key),
    CONSTRAINT FK_fact_devol_geografia    FOREIGN KEY (geografia_key)    REFERENCES gold.dim_geografia (geografia_key)
);
GO

-- 7. Hecho 3: Envíos / Logística (grano: 1 fila por pedido despachado / order_id, region)
CREATE TABLE gold.fact_envios (
    envio_key             BIGINT         IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_fact_envios PRIMARY KEY,
    order_id              NVARCHAR(100)  NOT NULL,
    region                NVARCHAR(100)  NOT NULL,
    fecha_pedido_key      INT            NOT NULL,
    fecha_envio_key       INT            NOT NULL,
    cliente_key           INT            NOT NULL,
    geografia_key         INT            NOT NULL,
    ship_mode             NVARCHAR(100)  NOT NULL,
    order_priority        NVARCHAR(100)  NOT NULL,
    lineas_pedido         INT            NOT NULL,
    total_unidades        INT            NOT NULL,
    ventas_pedido         DECIMAL(19, 4) NOT NULL,
    costo_envio_total     DECIMAL(19, 6) NOT NULL,
    ratio_envio_venta_pct DECIMAL(12, 4) NULL,
    dias_envio            INT            NOT NULL,
    sla_cumplido          BIT            NOT NULL,
    es_devuelto           BIT            NOT NULL,
    fecha_carga           DATETIME2      NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_fact_envios_nk UNIQUE (order_id, region),
    CONSTRAINT FK_fact_envios_fecha_pedido FOREIGN KEY (fecha_pedido_key) REFERENCES gold.dim_fecha (fecha_key),
    CONSTRAINT FK_fact_envios_fecha_envio  FOREIGN KEY (fecha_envio_key)  REFERENCES gold.dim_fecha (fecha_key),
    CONSTRAINT FK_fact_envios_cliente      FOREIGN KEY (cliente_key)      REFERENCES gold.dim_cliente (cliente_key),
    CONSTRAINT FK_fact_envios_geografia    FOREIGN KEY (geografia_key)    REFERENCES gold.dim_geografia (geografia_key)
);
GO

-- Índices en claves foráneas de los 3 hechos
CREATE INDEX IX_fact_ventas_fecha_pedido ON gold.fact_ventas (fecha_pedido_key) INCLUDE (sales, profit, quantity);
CREATE INDEX IX_fact_ventas_cliente      ON gold.fact_ventas (cliente_key);
CREATE INDEX IX_fact_ventas_producto     ON gold.fact_ventas (producto_key);
CREATE INDEX IX_fact_ventas_geografia    ON gold.fact_ventas (geografia_key);

CREATE INDEX IX_fact_devol_fecha_pedido  ON gold.fact_devoluciones (fecha_pedido_key) INCLUDE (monto_devuelto, ganancia_revertida);
CREATE INDEX IX_fact_devol_cliente       ON gold.fact_devoluciones (cliente_key);
CREATE INDEX IX_fact_devol_geografia     ON gold.fact_devoluciones (geografia_key);

CREATE INDEX IX_fact_envios_fecha_pedido ON gold.fact_envios (fecha_pedido_key) INCLUDE (costo_envio_total, dias_envio, sla_cumplido);
CREATE INDEX IX_fact_envios_cliente      ON gold.fact_envios (cliente_key);
CREATE INDEX IX_fact_envios_geografia    ON gold.fact_envios (geografia_key);
GO

-- Comprobar las 7 tablas creadas en Oro (4 dimensiones + 3 hechos)
SELECT t.name AS tabla_oro, COUNT(c.column_id) AS columnas
FROM sys.tables t
JOIN sys.columns c ON c.object_id = t.object_id
WHERE t.schema_id = SCHEMA_ID(N'gold')
GROUP BY t.name
ORDER BY t.name;