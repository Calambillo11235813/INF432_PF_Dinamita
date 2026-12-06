/*
===============================================================================
Script:      01_tablas_gold.sql
Propósito:   Crea el modelo dimensional físico de la Capa Oro (esquema
             constelación: varias estrellas que comparten dimensiones conformadas).

  DIMENSIONES (14) - todas con clave sustituta y miembro desconocido (-1)
    Conformadas por la carga ETL (gold.load_gold):
      1. dim_fecha            generada (2012-01-01 a 2017-12-31), clave AAAAMMDD
      2. dim_cliente          SCD Tipo 1
      3. dim_producto         SCD Tipo 2 (historia de nombre/categoría)
      4. dim_geografia        SCD Tipo 1 (orders + people + Banco Mundial)
      5. dim_pais             SCD Tipo 1 (orders + Banco Mundial)
      6. dim_mercado          SCD Tipo 1 (dimensión reducida de geografía)
      7. dim_categoria        SCD Tipo 1 (dimensión reducida de producto)
      8. dim_segmento         SCD Tipo 1 (dimensión reducida de cliente)
      9. dim_modo_envio       SCD Tipo 1 (incluye el SLA objetivo en días)
     10. dim_prioridad        SCD Tipo 1
     11. dim_tramo_descuento  SCD Tipo 1 (bandas de la política de descuentos)
     12. dim_responsable      SCD Tipo 1 (gerente regional de people.csv)
    Conformadas por la minería de datos (notebooks de Python):
     13. dim_modelo_ml        catálogo de modelos (semilla en gold.load_gold)
     14. dim_segmento_rfm     segmentos descubiertos por K-Means

  HECHOS (9)
    Cargados por gold.load_gold:
      1. fact_ventas            transaccional  - 1 fila por línea de pedido (row_id)
      2. fact_devoluciones      transaccional  - 1 fila por pedido devuelto (order_id, region)
      3. fact_envios            transaccional  - 1 fila por pedido despachado (order_id, region)
      4. fact_ventas_mensual    snapshot periódico agregado - 1 fila por
                                mes x mercado x subcategoría x segmento
    Cargados por los notebooks de minería (resultados guardados en Oro):
      5. fact_pronostico_ventas 1 fila por mes x modelo (Prophet, ARIMA, Naive)
      6. fact_evaluacion_modelo 1 fila por modelo x métrica x conjunto
      7. fact_segmentos_clientes 1 fila por cliente x modelo (K-Means)
      8. fact_riesgo_perdida    1 fila por línea de pedido x modelo (Árbol)
      9. fact_pca_paises        1 fila por país x modelo (PCA)
===============================================================================
*/
USE DW_Dinamita;
GO

/* ---------------------------------------------------------------------------
   Eliminar primero los hechos (integridad referencial) y luego dimensiones
   --------------------------------------------------------------------------- */
DECLARE @drop NVARCHAR(MAX) = N'';
SELECT @drop = @drop + N'IF OBJECT_ID(N''gold.' + t + N''', N''U'') IS NOT NULL DROP TABLE gold.' + t + N';' + CHAR(10)
FROM (VALUES
    (1,  N'fact_pca_paises'), (2,  N'fact_riesgo_perdida'), (3, N'fact_segmentos_clientes'),
    (4,  N'fact_evaluacion_modelo'), (5, N'fact_pronostico_ventas'), (6, N'fact_ventas_mensual'),
    (7,  N'fact_devoluciones'), (8, N'fact_envios'), (9, N'fact_ventas'),
    (10, N'dim_segmento_rfm'), (11, N'dim_modelo_ml'), (12, N'dim_responsable'),
    (13, N'dim_tramo_descuento'), (14, N'dim_prioridad'), (15, N'dim_modo_envio'),
    (16, N'dim_segmento'), (17, N'dim_categoria'), (18, N'dim_mercado'), (19, N'dim_pais'),
    (20, N'dim_geografia'), (21, N'dim_producto'), (22, N'dim_cliente'), (23, N'dim_fecha')
) AS x(orden, t)
ORDER BY orden;
EXEC sys.sp_executesql @drop;
GO

/* ===========================================================================
   DIMENSIONES
   =========================================================================== */

-- 1. Dimensión Fecha (generada; clave AAAAMMDD; -1 = Desconocido)
CREATE TABLE gold.dim_fecha (
    fecha_key        INT          NOT NULL CONSTRAINT PK_gold_dim_fecha PRIMARY KEY,
    fecha            DATE         NULL,
    anio             SMALLINT     NOT NULL,
    semestre         TINYINT      NOT NULL,
    trimestre        TINYINT      NOT NULL,
    nombre_trimestre NVARCHAR(10) NOT NULL,
    mes              TINYINT      NOT NULL,
    nombre_mes       NVARCHAR(20) NOT NULL,
    anio_mes         CHAR(7)      NOT NULL,
    inicio_mes       DATE         NULL,
    semana_anio      TINYINT      NOT NULL,
    dia              TINYINT      NOT NULL,
    dia_semana       TINYINT      NOT NULL,
    nombre_dia       NVARCHAR(20) NOT NULL,
    es_fin_semana    BIT          NOT NULL
);
GO

-- 2. Dimensión Cliente (SCD Tipo 1)
CREATE TABLE gold.dim_cliente (
    cliente_key         INT           IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_dim_cliente PRIMARY KEY,
    customer_id         NVARCHAR(50)  NOT NULL,
    segment             NVARCHAR(50)  NOT NULL,
    fecha_carga         DATETIME2     NOT NULL DEFAULT SYSDATETIME(),
    fecha_actualizacion DATETIME2     NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_dim_cliente_nk UNIQUE (customer_id)
);
GO

-- 3. Dimensión Producto (SCD Tipo 2)
CREATE TABLE gold.dim_producto (
    producto_key          INT           IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_dim_producto PRIMARY KEY,
    product_id            NVARCHAR(50)  NOT NULL,
    product_name          NVARCHAR(300) NOT NULL,
    category              NVARCHAR(50)  NOT NULL,
    sub_category          NVARCHAR(50)  NOT NULL,
    fecha_inicio_vigencia DATE          NOT NULL,
    fecha_fin_vigencia    DATE          NULL,
    es_vigente            BIT           NOT NULL DEFAULT 1,
    fecha_carga           DATETIME2     NOT NULL DEFAULT SYSDATETIME()
);
GO
CREATE INDEX IX_gold_dim_producto_nk_vigente ON gold.dim_producto (product_id, es_vigente);
GO

-- 4. Dimensión Geografía (SCD Tipo 1; integra orders + people + Banco Mundial)
CREATE TABLE gold.dim_geografia (
    geografia_key       INT           IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_dim_geografia PRIMARY KEY,
    market              NVARCHAR(50)  NOT NULL,
    region              NVARCHAR(50)  NOT NULL,
    country             NVARCHAR(100) NOT NULL,
    state               NVARCHAR(100) NOT NULL,
    city                NVARCHAR(100) NOT NULL,
    postal_code         NVARCHAR(20)  NOT NULL,
    responsable_region  NVARCHAR(50)  NOT NULL,
    iso3_code           CHAR(3)       NOT NULL,
    wb_region           NVARCHAR(100) NOT NULL,
    income_level        NVARCHAR(100) NOT NULL,
    capital_city        NVARCHAR(100) NOT NULL,
    fecha_carga         DATETIME2     NOT NULL DEFAULT SYSDATETIME(),
    fecha_actualizacion DATETIME2     NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_dim_geografia_nk UNIQUE (market, region, country, state, city, postal_code)
);
GO

-- 5. Dimensión País (SCD Tipo 1; Global Superstore + Banco Mundial)
CREATE TABLE gold.dim_pais (
    pais_key            INT           IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_dim_pais PRIMARY KEY,
    country             NVARCHAR(100) NOT NULL,
    market              NVARCHAR(50)  NOT NULL,
    iso3_code           CHAR(3)       NOT NULL,
    iso2_code           NVARCHAR(10)  NOT NULL,
    wb_region           NVARCHAR(100) NOT NULL,
    income_level        NVARCHAR(100) NOT NULL,
    lending_type        NVARCHAR(100) NOT NULL,
    capital_city        NVARCHAR(100) NOT NULL,
    latitude            DECIMAL(9, 6) NULL,
    longitude           DECIMAL(9, 6) NULL,
    tiene_dato_wb       BIT           NOT NULL,
    fecha_carga         DATETIME2     NOT NULL DEFAULT SYSDATETIME(),
    fecha_actualizacion DATETIME2     NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_dim_pais_nk UNIQUE (country)
);
GO

-- 6. Dimensión Mercado (SCD Tipo 1)
CREATE TABLE gold.dim_mercado (
    mercado_key   INT           IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_dim_mercado PRIMARY KEY,
    market        NVARCHAR(50)  NOT NULL,
    mercado_es    NVARCHAR(50)  NOT NULL,
    num_regiones  INT           NOT NULL,
    num_paises    INT           NOT NULL,
    fecha_carga   DATETIME2     NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_dim_mercado_nk UNIQUE (market)
);
GO

-- 7. Dimensión Categoría (SCD Tipo 1; jerarquía categoría > subcategoría)
CREATE TABLE gold.dim_categoria (
    categoria_key   INT          IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_dim_categoria PRIMARY KEY,
    category        NVARCHAR(50) NOT NULL,
    sub_category    NVARCHAR(50) NOT NULL,
    categoria_es    NVARCHAR(50) NOT NULL,
    fecha_carga     DATETIME2    NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_dim_categoria_nk UNIQUE (category, sub_category)
);
GO

-- 8. Dimensión Segmento de cliente (SCD Tipo 1)
CREATE TABLE gold.dim_segmento (
    segmento_key  INT          IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_dim_segmento PRIMARY KEY,
    segment       NVARCHAR(50) NOT NULL,
    segmento_es   NVARCHAR(50) NOT NULL,
    fecha_carga   DATETIME2    NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_dim_segmento_nk UNIQUE (segment)
);
GO

-- 9. Dimensión Modo de envío (SCD Tipo 1; política de SLA en días)
CREATE TABLE gold.dim_modo_envio (
    modo_envio_key    INT          IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_dim_modo_envio PRIMARY KEY,
    ship_mode         NVARCHAR(50) NOT NULL,
    modo_envio_es     NVARCHAR(50) NOT NULL,
    sla_dias_objetivo INT          NOT NULL,
    orden             TINYINT      NOT NULL,
    fecha_carga       DATETIME2    NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_dim_modo_envio_nk UNIQUE (ship_mode)
);
GO

-- 10. Dimensión Prioridad del pedido (SCD Tipo 1)
CREATE TABLE gold.dim_prioridad (
    prioridad_key   INT          IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_dim_prioridad PRIMARY KEY,
    order_priority  NVARCHAR(50) NOT NULL,
    prioridad_es    NVARCHAR(50) NOT NULL,
    orden           TINYINT      NOT NULL,
    fecha_carga     DATETIME2    NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_dim_prioridad_nk UNIQUE (order_priority)
);
GO

-- 11. Dimensión Tramo de descuento (SCD Tipo 1; bandas de la política comercial)
CREATE TABLE gold.dim_tramo_descuento (
    tramo_descuento_key INT           IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_dim_tramo_descuento PRIMARY KEY,
    codigo_tramo        NVARCHAR(20)  NOT NULL,
    tramo               NVARCHAR(50)  NOT NULL,
    limite_inferior     DECIMAL(6, 4) NOT NULL,   -- excluyente (salvo el tramo 0)
    limite_superior     DECIMAL(6, 4) NOT NULL,   -- incluyente
    orden               TINYINT       NOT NULL,
    fecha_carga         DATETIME2     NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_dim_tramo_descuento_nk UNIQUE (codigo_tramo)
);
GO

-- 12. Dimensión Responsable regional (SCD Tipo 1; people.csv anonimizado)
CREATE TABLE gold.dim_responsable (
    responsable_key     INT          IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_dim_responsable PRIMARY KEY,
    region              NVARCHAR(50) NOT NULL,
    market              NVARCHAR(50) NOT NULL,
    responsable         NVARCHAR(50) NOT NULL,
    fecha_carga         DATETIME2    NOT NULL DEFAULT SYSDATETIME(),
    fecha_actualizacion DATETIME2    NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_dim_responsable_nk UNIQUE (region)
);
GO

-- 13. Dimensión Modelo de minería (catálogo; la carga siembra los 6 modelos)
CREATE TABLE gold.dim_modelo_ml (
    modelo_key          INT            IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_dim_modelo_ml PRIMARY KEY,
    codigo_modelo       NVARCHAR(30)   NOT NULL,
    nombre_modelo       NVARCHAR(100)  NOT NULL,
    familia             NVARCHAR(50)   NOT NULL,
    decision_id         CHAR(2)        NOT NULL,
    notebook            NVARCHAR(100)  NOT NULL,
    parametros          NVARCHAR(1000) NULL,      -- lo completa el notebook
    es_modelo_elegido   BIT            NOT NULL DEFAULT 0,
    fecha_entrenamiento DATETIME2      NULL,      -- lo completa el notebook
    CONSTRAINT UQ_gold_dim_modelo_ml_nk UNIQUE (codigo_modelo)
);
GO

-- 14. Dimensión Segmento RFM (la crea el notebook de K-Means)
CREATE TABLE gold.dim_segmento_rfm (
    segmento_rfm_key   INT            IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_dim_segmento_rfm PRIMARY KEY,
    cluster_id         INT            NOT NULL,
    nombre_segmento    NVARCHAR(50)   NOT NULL,
    descripcion        NVARCHAR(300)  NOT NULL,
    accion_recomendada NVARCHAR(300)  NOT NULL,
    CONSTRAINT UQ_gold_dim_segmento_rfm_nk UNIQUE (cluster_id)
);
GO

/* ===========================================================================
   HECHOS
   =========================================================================== */

-- H1. Ventas (grano: 1 fila por línea de pedido / row_id)
CREATE TABLE gold.fact_ventas (
    venta_key           BIGINT         IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_fact_ventas PRIMARY KEY,
    row_id              INT            NOT NULL,     -- dimensión degenerada
    order_id            NVARCHAR(50)   NOT NULL,     -- dimensión degenerada
    fecha_pedido_key    INT            NOT NULL,
    fecha_envio_key     INT            NOT NULL,
    cliente_key         INT            NOT NULL,
    producto_key        INT            NOT NULL,
    geografia_key       INT            NOT NULL,
    modo_envio_key      INT            NOT NULL,
    prioridad_key       INT            NOT NULL,
    tramo_descuento_key INT            NOT NULL,
    sales               DECIMAL(19, 4) NOT NULL,
    quantity            INT            NOT NULL,
    discount            DECIMAL(12, 6) NOT NULL,
    profit              DECIMAL(19, 4) NOT NULL,
    shipping_cost       DECIMAL(19, 6) NOT NULL,
    dias_envio          INT            NOT NULL,
    margen_pct          DECIMAL(12, 4) NULL,
    es_devuelto         BIT            NOT NULL,
    es_perdida          BIT            NOT NULL,
    fecha_carga         DATETIME2      NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_fact_ventas_row_id UNIQUE (row_id),
    CONSTRAINT FK_fact_ventas_fecha_pedido FOREIGN KEY (fecha_pedido_key)    REFERENCES gold.dim_fecha (fecha_key),
    CONSTRAINT FK_fact_ventas_fecha_envio  FOREIGN KEY (fecha_envio_key)     REFERENCES gold.dim_fecha (fecha_key),
    CONSTRAINT FK_fact_ventas_cliente      FOREIGN KEY (cliente_key)         REFERENCES gold.dim_cliente (cliente_key),
    CONSTRAINT FK_fact_ventas_producto     FOREIGN KEY (producto_key)        REFERENCES gold.dim_producto (producto_key),
    CONSTRAINT FK_fact_ventas_geografia    FOREIGN KEY (geografia_key)       REFERENCES gold.dim_geografia (geografia_key),
    CONSTRAINT FK_fact_ventas_modo_envio   FOREIGN KEY (modo_envio_key)      REFERENCES gold.dim_modo_envio (modo_envio_key),
    CONSTRAINT FK_fact_ventas_prioridad    FOREIGN KEY (prioridad_key)       REFERENCES gold.dim_prioridad (prioridad_key),
    CONSTRAINT FK_fact_ventas_tramo        FOREIGN KEY (tramo_descuento_key) REFERENCES gold.dim_tramo_descuento (tramo_descuento_key)
);
GO

-- H2. Devoluciones (grano: 1 fila por pedido devuelto / order_id, region)
CREATE TABLE gold.fact_devoluciones (
    devolucion_key      BIGINT         IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_fact_devoluciones PRIMARY KEY,
    order_id            NVARCHAR(50)   NOT NULL,
    region              NVARCHAR(50)   NOT NULL,
    fecha_pedido_key    INT            NOT NULL,
    cliente_key         INT            NOT NULL,
    geografia_key       INT            NOT NULL,
    responsable_key     INT            NOT NULL,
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
    CONSTRAINT FK_fact_devol_geografia    FOREIGN KEY (geografia_key)    REFERENCES gold.dim_geografia (geografia_key),
    CONSTRAINT FK_fact_devol_responsable  FOREIGN KEY (responsable_key)  REFERENCES gold.dim_responsable (responsable_key)
);
GO

-- H3. Envíos / Logística (grano: 1 fila por pedido despachado / order_id, region)
CREATE TABLE gold.fact_envios (
    envio_key             BIGINT         IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_fact_envios PRIMARY KEY,
    order_id              NVARCHAR(50)   NOT NULL,
    region                NVARCHAR(50)   NOT NULL,
    fecha_pedido_key      INT            NOT NULL,
    fecha_envio_key       INT            NOT NULL,
    cliente_key           INT            NOT NULL,
    geografia_key         INT            NOT NULL,
    modo_envio_key        INT            NOT NULL,
    prioridad_key         INT            NOT NULL,
    lineas_pedido         INT            NOT NULL,
    total_unidades        INT            NOT NULL,
    ventas_pedido         DECIMAL(19, 4) NOT NULL,
    costo_envio_total     DECIMAL(19, 6) NOT NULL,
    ratio_envio_venta_pct DECIMAL(12, 4) NULL,
    dias_envio            INT            NOT NULL,
    sla_dias_objetivo     INT            NOT NULL,
    sla_cumplido          BIT            NOT NULL,
    es_devuelto           BIT            NOT NULL,
    fecha_carga           DATETIME2      NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_fact_envios_nk UNIQUE (order_id, region),
    CONSTRAINT FK_fact_envios_fecha_pedido FOREIGN KEY (fecha_pedido_key) REFERENCES gold.dim_fecha (fecha_key),
    CONSTRAINT FK_fact_envios_fecha_envio  FOREIGN KEY (fecha_envio_key)  REFERENCES gold.dim_fecha (fecha_key),
    CONSTRAINT FK_fact_envios_cliente      FOREIGN KEY (cliente_key)      REFERENCES gold.dim_cliente (cliente_key),
    CONSTRAINT FK_fact_envios_geografia    FOREIGN KEY (geografia_key)    REFERENCES gold.dim_geografia (geografia_key),
    CONSTRAINT FK_fact_envios_modo_envio   FOREIGN KEY (modo_envio_key)   REFERENCES gold.dim_modo_envio (modo_envio_key),
    CONSTRAINT FK_fact_envios_prioridad    FOREIGN KEY (prioridad_key)    REFERENCES gold.dim_prioridad (prioridad_key)
);
GO

-- H4. Ventas mensuales (snapshot periódico agregado;
--     grano: 1 fila por mes x mercado x subcategoría x segmento)
CREATE TABLE gold.fact_ventas_mensual (
    ventas_mensual_key  BIGINT         IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_fact_ventas_mensual PRIMARY KEY,
    fecha_mes_key       INT            NOT NULL,     -- primer día del mes (AAAAMM01)
    mercado_key         INT            NOT NULL,
    categoria_key       INT            NOT NULL,
    segmento_key        INT            NOT NULL,
    lineas_venta        INT            NOT NULL,
    pedidos             INT            NOT NULL,     -- semiaditiva: no sumar entre segmentos/categorías
    unidades            INT            NOT NULL,
    ventas              DECIMAL(19, 4) NOT NULL,
    ganancia            DECIMAL(19, 4) NOT NULL,
    costo_envio         DECIMAL(19, 6) NOT NULL,
    descuento_promedio  DECIMAL(12, 6) NOT NULL,
    lineas_con_perdida  INT            NOT NULL,
    lineas_devueltas    INT            NOT NULL,
    fecha_carga         DATETIME2      NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_fact_ventas_mensual_nk UNIQUE (fecha_mes_key, mercado_key, categoria_key, segmento_key),
    CONSTRAINT FK_fact_vm_fecha     FOREIGN KEY (fecha_mes_key) REFERENCES gold.dim_fecha (fecha_key),
    CONSTRAINT FK_fact_vm_mercado   FOREIGN KEY (mercado_key)   REFERENCES gold.dim_mercado (mercado_key),
    CONSTRAINT FK_fact_vm_categoria FOREIGN KEY (categoria_key) REFERENCES gold.dim_categoria (categoria_key),
    CONSTRAINT FK_fact_vm_segmento  FOREIGN KEY (segmento_key)  REFERENCES gold.dim_segmento (segmento_key)
);
GO

-- H5. Pronóstico de ventas (grano: 1 fila por mes x modelo; Prophet, ARIMA y Naive)
CREATE TABLE gold.fact_pronostico_ventas (
    pronostico_key      BIGINT         IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_fact_pronostico_ventas PRIMARY KEY,
    fecha_mes_key       INT            NOT NULL,
    modelo_key          INT            NOT NULL,
    tipo_periodo        NVARCHAR(20)   NOT NULL,     -- Entrenamiento | Prueba | Futuro
    venta_real          DECIMAL(19, 2) NULL,         -- NULL en los meses futuros
    venta_pronosticada  DECIMAL(19, 2) NOT NULL,
    limite_inferior     DECIMAL(19, 2) NULL,         -- intervalo de predicción 95 %
    limite_superior     DECIMAL(19, 2) NULL,
    error_absoluto      DECIMAL(19, 2) NULL,
    fecha_ejecucion     DATETIME2      NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_fact_pronostico_nk UNIQUE (fecha_mes_key, modelo_key),
    CONSTRAINT CK_fact_pronostico_tipo CHECK (tipo_periodo IN (N'Entrenamiento', N'Prueba', N'Futuro')),
    CONSTRAINT FK_fact_pron_fecha  FOREIGN KEY (fecha_mes_key) REFERENCES gold.dim_fecha (fecha_key),
    CONSTRAINT FK_fact_pron_modelo FOREIGN KEY (modelo_key)    REFERENCES gold.dim_modelo_ml (modelo_key)
);
GO

-- H6. Evaluación de modelos (grano: 1 fila por modelo x métrica x conjunto)
CREATE TABLE gold.fact_evaluacion_modelo (
    evaluacion_key   BIGINT         IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_fact_evaluacion_modelo PRIMARY KEY,
    modelo_key       INT            NOT NULL,
    metrica          NVARCHAR(50)   NOT NULL,
    conjunto         NVARCHAR(30)   NOT NULL,     -- Prueba | Validación cruzada | Entrenamiento | Total
    valor            DECIMAL(19, 6) NOT NULL,
    fecha_ejecucion  DATETIME2      NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_fact_evaluacion_nk UNIQUE (modelo_key, metrica, conjunto),
    CONSTRAINT FK_fact_eval_modelo FOREIGN KEY (modelo_key) REFERENCES gold.dim_modelo_ml (modelo_key)
);
GO

-- H7. Segmentos de clientes (grano: 1 fila por cliente x modelo; K-Means sobre RFM)
CREATE TABLE gold.fact_segmentos_clientes (
    segmento_cliente_key BIGINT         IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_fact_segmentos_clientes PRIMARY KEY,
    cliente_key          INT            NOT NULL,
    segmento_rfm_key     INT            NOT NULL,
    modelo_key           INT            NOT NULL,
    recency_dias         INT            NOT NULL,
    frequency_pedidos    INT            NOT NULL,
    monetary_ventas      DECIMAL(19, 2) NOT NULL,
    ganancia_total       DECIMAL(19, 2) NOT NULL,
    distancia_centroide  DECIMAL(19, 6) NOT NULL,
    fecha_ejecucion      DATETIME2      NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_fact_segmentos_nk UNIQUE (cliente_key, modelo_key),
    CONSTRAINT FK_fact_seg_cliente  FOREIGN KEY (cliente_key)      REFERENCES gold.dim_cliente (cliente_key),
    CONSTRAINT FK_fact_seg_segmento FOREIGN KEY (segmento_rfm_key) REFERENCES gold.dim_segmento_rfm (segmento_rfm_key),
    CONSTRAINT FK_fact_seg_modelo   FOREIGN KEY (modelo_key)       REFERENCES gold.dim_modelo_ml (modelo_key)
);
GO

-- H8. Riesgo de pérdida (grano: 1 fila por línea de pedido x modelo; Árbol de decisión)
CREATE TABLE gold.fact_riesgo_perdida (
    riesgo_key        BIGINT         IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_fact_riesgo_perdida PRIMARY KEY,
    row_id            INT            NOT NULL,     -- dimensión degenerada (enlaza con fact_ventas)
    fecha_pedido_key  INT            NOT NULL,
    producto_key      INT            NOT NULL,
    geografia_key     INT            NOT NULL,
    tramo_descuento_key INT          NOT NULL,
    modelo_key        INT            NOT NULL,
    conjunto          NVARCHAR(20)   NOT NULL,     -- Entrenamiento | Prueba
    perdida_real      BIT            NOT NULL,
    perdida_predicha  BIT            NOT NULL,
    prob_perdida      DECIMAL(9, 6)  NOT NULL,
    nivel_riesgo      NVARCHAR(10)   NOT NULL,     -- Bajo | Medio | Alto
    fecha_ejecucion   DATETIME2      NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_fact_riesgo_nk UNIQUE (row_id, modelo_key),
    CONSTRAINT FK_fact_riesgo_fecha    FOREIGN KEY (fecha_pedido_key)    REFERENCES gold.dim_fecha (fecha_key),
    CONSTRAINT FK_fact_riesgo_producto FOREIGN KEY (producto_key)        REFERENCES gold.dim_producto (producto_key),
    CONSTRAINT FK_fact_riesgo_geo      FOREIGN KEY (geografia_key)       REFERENCES gold.dim_geografia (geografia_key),
    CONSTRAINT FK_fact_riesgo_tramo    FOREIGN KEY (tramo_descuento_key) REFERENCES gold.dim_tramo_descuento (tramo_descuento_key),
    CONSTRAINT FK_fact_riesgo_modelo   FOREIGN KEY (modelo_key)          REFERENCES gold.dim_modelo_ml (modelo_key)
);
GO

-- H9. PCA de países (grano: 1 fila por país x modelo)
CREATE TABLE gold.fact_pca_paises (
    pca_pais_key     BIGINT         IDENTITY(1,1) NOT NULL CONSTRAINT PK_gold_fact_pca_paises PRIMARY KEY,
    pais_key         INT            NOT NULL,
    modelo_key       INT            NOT NULL,
    pc1              DECIMAL(19, 6) NOT NULL,
    pc2              DECIMAL(19, 6) NOT NULL,
    pc3              DECIMAL(19, 6) NOT NULL,
    perfil_pais      NVARCHAR(50)   NOT NULL,
    ventas_totales   DECIMAL(19, 2) NOT NULL,
    margen_pct       DECIMAL(10, 2) NOT NULL,
    fecha_ejecucion  DATETIME2      NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_gold_fact_pca_nk UNIQUE (pais_key, modelo_key),
    CONSTRAINT FK_fact_pca_pais   FOREIGN KEY (pais_key)   REFERENCES gold.dim_pais (pais_key),
    CONSTRAINT FK_fact_pca_modelo FOREIGN KEY (modelo_key) REFERENCES gold.dim_modelo_ml (modelo_key)
);
GO

/* ===========================================================================
   ÍNDICES sobre claves foráneas de los hechos (diseño físico)
   =========================================================================== */
CREATE INDEX IX_fact_ventas_fecha_pedido ON gold.fact_ventas (fecha_pedido_key) INCLUDE (sales, profit, quantity);
CREATE INDEX IX_fact_ventas_cliente      ON gold.fact_ventas (cliente_key);
CREATE INDEX IX_fact_ventas_producto     ON gold.fact_ventas (producto_key);
CREATE INDEX IX_fact_ventas_geografia    ON gold.fact_ventas (geografia_key);
CREATE INDEX IX_fact_ventas_modo_envio   ON gold.fact_ventas (modo_envio_key);
CREATE INDEX IX_fact_ventas_tramo        ON gold.fact_ventas (tramo_descuento_key) INCLUDE (sales, profit, es_perdida);
CREATE INDEX IX_fact_ventas_order        ON gold.fact_ventas (order_id);

CREATE INDEX IX_fact_devol_fecha_pedido  ON gold.fact_devoluciones (fecha_pedido_key) INCLUDE (monto_devuelto, ganancia_revertida);
CREATE INDEX IX_fact_devol_cliente       ON gold.fact_devoluciones (cliente_key);
CREATE INDEX IX_fact_devol_geografia     ON gold.fact_devoluciones (geografia_key);
CREATE INDEX IX_fact_devol_responsable   ON gold.fact_devoluciones (responsable_key);

CREATE INDEX IX_fact_envios_fecha_pedido ON gold.fact_envios (fecha_pedido_key) INCLUDE (costo_envio_total, dias_envio, sla_cumplido);
CREATE INDEX IX_fact_envios_cliente      ON gold.fact_envios (cliente_key);
CREATE INDEX IX_fact_envios_geografia    ON gold.fact_envios (geografia_key);
CREATE INDEX IX_fact_envios_modo_envio   ON gold.fact_envios (modo_envio_key);

CREATE INDEX IX_fact_vm_mercado          ON gold.fact_ventas_mensual (mercado_key);
CREATE INDEX IX_fact_vm_categoria        ON gold.fact_ventas_mensual (categoria_key);
CREATE INDEX IX_fact_vm_segmento         ON gold.fact_ventas_mensual (segmento_key);

CREATE INDEX IX_fact_pron_modelo         ON gold.fact_pronostico_ventas (modelo_key);
CREATE INDEX IX_fact_seg_segmento        ON gold.fact_segmentos_clientes (segmento_rfm_key);
CREATE INDEX IX_fact_riesgo_producto     ON gold.fact_riesgo_perdida (producto_key);
CREATE INDEX IX_fact_riesgo_geo          ON gold.fact_riesgo_perdida (geografia_key);
GO

-- Comprobar las tablas creadas en Oro (14 dimensiones + 9 hechos)
SELECT
    CASE WHEN t.name LIKE N'dim[_]%' THEN N'Dimensión' ELSE N'Hecho' END AS tipo,
    t.name AS tabla_oro,
    COUNT(c.column_id) AS columnas
FROM sys.tables t
JOIN sys.columns c ON c.object_id = t.object_id
WHERE t.schema_id = SCHEMA_ID(N'gold')
GROUP BY t.name
ORDER BY tipo, t.name;
