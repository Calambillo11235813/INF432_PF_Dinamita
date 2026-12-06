/*
===============================================================================
Script:      04_diccionario_datos.sql
Propósito:   Diccionario de datos de la Capa Oro. Registra la descripción de
             cada tabla y de cada columna como propiedad extendida
             (MS_Description), visible en SSMS y en Power BI, y la expone en la
             vista gold.vw_diccionario_datos (tabla, tipo, grano, columna, tipo
             de dato, nulabilidad, clave y descripción).
             Re-ejecutable: actualiza la propiedad si ya existe.
===============================================================================
*/
USE DW_Dinamita;
GO

IF OBJECT_ID(N'tempdb..#dic_tabla') IS NOT NULL DROP TABLE #dic_tabla;
IF OBJECT_ID(N'tempdb..#dic_col')   IS NOT NULL DROP TABLE #dic_col;

CREATE TABLE #dic_tabla (tabla SYSNAME, descripcion NVARCHAR(1000));
CREATE TABLE #dic_col   (tabla SYSNAME, columna SYSNAME, descripcion NVARCHAR(1000));

INSERT INTO #dic_tabla (tabla, descripcion) VALUES
(N'dim_fecha',              N'Dimensión de fechas generada (calendario 2012-2017). Grano: un día. Clave AAAAMMDD; -1 = desconocido. Rol doble: fecha de pedido y fecha de envío.'),
(N'dim_cliente',            N'Dimensión de clientes anonimizados (sin nombre). Grano: un cliente (customer_id). SCD Tipo 1.'),
(N'dim_producto',           N'Dimensión de productos. Grano: una versión de producto. SCD Tipo 2 sobre nombre, categoría y subcategoría.'),
(N'dim_geografia',          N'Dimensión geográfica conformada de tres fuentes (orders, people y Banco Mundial). Grano: mercado+región+país+estado+ciudad+código postal. SCD Tipo 1.'),
(N'dim_pais',               N'Dimensión de países conformada con atributos económicos del Banco Mundial. Grano: un país. SCD Tipo 1.'),
(N'dim_mercado',            N'Dimensión reducida de mercados comerciales. Grano: un mercado. SCD Tipo 1.'),
(N'dim_categoria',          N'Dimensión reducida de la jerarquía de producto. Grano: categoría+subcategoría. SCD Tipo 1.'),
(N'dim_segmento',           N'Dimensión reducida del segmento comercial del cliente. Grano: un segmento. SCD Tipo 1.'),
(N'dim_modo_envio',         N'Dimensión de modos de envío con el SLA objetivo en días (política de servicio). Grano: un modo. SCD Tipo 1.'),
(N'dim_prioridad',          N'Dimensión de prioridad del pedido. Grano: una prioridad. SCD Tipo 1.'),
(N'dim_tramo_descuento',    N'Dimensión de bandas de la política de descuentos. Grano: un tramo. SCD Tipo 1.'),
(N'dim_responsable',        N'Dimensión de gerentes regionales (people.csv, código anonimizado). Grano: una región. SCD Tipo 1.'),
(N'dim_modelo_ml',          N'Catálogo de modelos de minería de datos y la decisión de la matriz a la que apoyan. Grano: un modelo.'),
(N'dim_segmento_rfm',       N'Segmentos de clientes descubiertos por K-Means sobre RFM, con su acción recomendada. Grano: un cluster.'),
(N'fact_ventas',            N'Hecho transaccional de ventas. Grano: una línea de pedido (row_id).'),
(N'fact_devoluciones',      N'Hecho transaccional de devoluciones. Grano: un pedido devuelto en una región (order_id + region).'),
(N'fact_envios',            N'Hecho transaccional de logística. Grano: un pedido despachado en una región (order_id + region).'),
(N'fact_ventas_mensual',    N'Snapshot periódico agregado. Grano: mes x mercado x subcategoría x segmento.'),
(N'fact_pronostico_ventas', N'Resultados de pronóstico (Prophet, ARIMA y referencia). Grano: mes x modelo.'),
(N'fact_evaluacion_modelo', N'Métricas de evaluación de cada modelo de minería. Grano: modelo x métrica x conjunto.'),
(N'fact_segmentos_clientes',N'Asignación de cada cliente a un segmento RFM (K-Means). Grano: cliente x modelo.'),
(N'fact_riesgo_perdida',    N'Predicción de riesgo de pérdida por línea (árbol de decisión). Grano: línea de pedido x modelo.'),
(N'fact_pca_paises',        N'Coordenadas de cada país en los componentes principales (PCA). Grano: país x modelo.');

INSERT INTO #dic_col (tabla, columna, descripcion) VALUES
-- dim_fecha
(N'dim_fecha', N'fecha_key', N'Clave sustituta inteligente AAAAMMDD; -1 = desconocido.'),
(N'dim_fecha', N'fecha', N'Fecha del calendario.'),
(N'dim_fecha', N'anio', N'Año.'),
(N'dim_fecha', N'semestre', N'Semestre (1 o 2).'),
(N'dim_fecha', N'trimestre', N'Trimestre (1 a 4).'),
(N'dim_fecha', N'nombre_trimestre', N'Etiqueta del trimestre (T1..T4).'),
(N'dim_fecha', N'mes', N'Número de mes (1 a 12).'),
(N'dim_fecha', N'nombre_mes', N'Nombre del mes en español.'),
(N'dim_fecha', N'anio_mes', N'Año y mes en formato AAAA-MM.'),
(N'dim_fecha', N'inicio_mes', N'Primer día del mes (para series mensuales).'),
(N'dim_fecha', N'semana_anio', N'Semana ISO del año.'),
(N'dim_fecha', N'dia', N'Día del mes.'),
(N'dim_fecha', N'dia_semana', N'Día de la semana (1 = lunes ... 7 = domingo).'),
(N'dim_fecha', N'nombre_dia', N'Nombre del día en español.'),
(N'dim_fecha', N'es_fin_semana', N'1 si es sábado o domingo.'),
-- dim_cliente
(N'dim_cliente', N'cliente_key', N'Clave sustituta; -1 = desconocido.'),
(N'dim_cliente', N'customer_id', N'Clave de negocio del cliente (código anonimizado).'),
(N'dim_cliente', N'segment', N'Segmento comercial (Consumer, Corporate, Home Office).'),
(N'dim_cliente', N'fecha_carga', N'Fecha en que se insertó el registro.'),
(N'dim_cliente', N'fecha_actualizacion', N'Fecha de la última sobrescritura SCD1.'),
-- dim_producto
(N'dim_producto', N'producto_key', N'Clave sustituta de la versión; -1 = desconocido.'),
(N'dim_producto', N'product_id', N'Clave de negocio del producto.'),
(N'dim_producto', N'product_name', N'Nombre comercial del producto.'),
(N'dim_producto', N'category', N'Categoría (Furniture, Office Supplies, Technology).'),
(N'dim_producto', N'sub_category', N'Subcategoría (17 valores).'),
(N'dim_producto', N'fecha_inicio_vigencia', N'Inicio de vigencia de la versión (SCD2).'),
(N'dim_producto', N'fecha_fin_vigencia', N'Fin de vigencia de la versión; NULL si está vigente.'),
(N'dim_producto', N'es_vigente', N'1 = versión vigente.'),
(N'dim_producto', N'fecha_carga', N'Fecha en que se insertó la versión.'),
-- dim_geografia
(N'dim_geografia', N'geografia_key', N'Clave sustituta; -1 = desconocido.'),
(N'dim_geografia', N'market', N'Mercado comercial (orders.csv).'),
(N'dim_geografia', N'region', N'Región comercial (orders.csv).'),
(N'dim_geografia', N'country', N'País (orders.csv).'),
(N'dim_geografia', N'state', N'Estado o provincia.'),
(N'dim_geografia', N'city', N'Ciudad.'),
(N'dim_geografia', N'postal_code', N'Código postal; "Sin código" si la fuente no lo trae.'),
(N'dim_geografia', N'responsable_region', N'Código del gerente regional (people.csv).'),
(N'dim_geografia', N'iso3_code', N'Código ISO-3 del país (Banco Mundial); N/A si no hay coincidencia.'),
(N'dim_geografia', N'wb_region', N'Región del Banco Mundial.'),
(N'dim_geografia', N'income_level', N'Nivel de ingreso del país según el Banco Mundial.'),
(N'dim_geografia', N'capital_city', N'Capital del país (Banco Mundial).'),
(N'dim_geografia', N'fecha_carga', N'Fecha en que se insertó el registro.'),
(N'dim_geografia', N'fecha_actualizacion', N'Fecha de la última sobrescritura SCD1.'),
-- dim_pais
(N'dim_pais', N'pais_key', N'Clave sustituta; -1 = desconocido.'),
(N'dim_pais', N'country', N'Clave de negocio: nombre del país en Global Superstore.'),
(N'dim_pais', N'market', N'Mercado comercial al que pertenece el país.'),
(N'dim_pais', N'iso3_code', N'Código ISO-3 (Banco Mundial).'),
(N'dim_pais', N'iso2_code', N'Código ISO-2 (Banco Mundial).'),
(N'dim_pais', N'wb_region', N'Región del Banco Mundial.'),
(N'dim_pais', N'income_level', N'Nivel de ingreso (Banco Mundial).'),
(N'dim_pais', N'lending_type', N'Tipo de préstamo del Banco Mundial (IBRD, IDA, Blend...).'),
(N'dim_pais', N'capital_city', N'Capital del país.'),
(N'dim_pais', N'latitude', N'Latitud de la capital.'),
(N'dim_pais', N'longitude', N'Longitud de la capital.'),
(N'dim_pais', N'tiene_dato_wb', N'1 si el país se encontró en el catálogo del Banco Mundial.'),
(N'dim_pais', N'fecha_carga', N'Fecha en que se insertó el registro.'),
(N'dim_pais', N'fecha_actualizacion', N'Fecha de la última sobrescritura SCD1.'),
-- dim_mercado
(N'dim_mercado', N'mercado_key', N'Clave sustituta; -1 = desconocido.'),
(N'dim_mercado', N'market', N'Clave de negocio del mercado.'),
(N'dim_mercado', N'mercado_es', N'Nombre del mercado en español.'),
(N'dim_mercado', N'num_regiones', N'Cantidad de regiones del mercado.'),
(N'dim_mercado', N'num_paises', N'Cantidad de países del mercado.'),
(N'dim_mercado', N'fecha_carga', N'Fecha en que se insertó el registro.'),
-- dim_categoria
(N'dim_categoria', N'categoria_key', N'Clave sustituta; -1 = desconocido.'),
(N'dim_categoria', N'category', N'Categoría (clave de negocio, parte 1).'),
(N'dim_categoria', N'sub_category', N'Subcategoría (clave de negocio, parte 2).'),
(N'dim_categoria', N'categoria_es', N'Nombre de la categoría en español.'),
(N'dim_categoria', N'fecha_carga', N'Fecha en que se insertó el registro.'),
-- dim_segmento
(N'dim_segmento', N'segmento_key', N'Clave sustituta; -1 = desconocido.'),
(N'dim_segmento', N'segment', N'Clave de negocio del segmento.'),
(N'dim_segmento', N'segmento_es', N'Nombre del segmento en español.'),
(N'dim_segmento', N'fecha_carga', N'Fecha en que se insertó el registro.'),
-- dim_modo_envio
(N'dim_modo_envio', N'modo_envio_key', N'Clave sustituta; -1 = desconocido.'),
(N'dim_modo_envio', N'ship_mode', N'Clave de negocio del modo de envío.'),
(N'dim_modo_envio', N'modo_envio_es', N'Nombre del modo de envío en español.'),
(N'dim_modo_envio', N'sla_dias_objetivo', N'Días máximos prometidos entre pedido y envío (política de servicio).'),
(N'dim_modo_envio', N'orden', N'Orden de presentación (del más rápido al más lento).'),
(N'dim_modo_envio', N'fecha_carga', N'Fecha en que se insertó el registro.'),
-- dim_prioridad
(N'dim_prioridad', N'prioridad_key', N'Clave sustituta; -1 = desconocido.'),
(N'dim_prioridad', N'order_priority', N'Clave de negocio de la prioridad.'),
(N'dim_prioridad', N'prioridad_es', N'Prioridad en español.'),
(N'dim_prioridad', N'orden', N'Orden de presentación (1 = crítica).'),
(N'dim_prioridad', N'fecha_carga', N'Fecha en que se insertó el registro.'),
-- dim_tramo_descuento
(N'dim_tramo_descuento', N'tramo_descuento_key', N'Clave sustituta; -1 = desconocido.'),
(N'dim_tramo_descuento', N'codigo_tramo', N'Clave de negocio del tramo (T0..T4).'),
(N'dim_tramo_descuento', N'tramo', N'Descripción del tramo.'),
(N'dim_tramo_descuento', N'limite_inferior', N'Límite inferior del descuento (excluyente, salvo T0).'),
(N'dim_tramo_descuento', N'limite_superior', N'Límite superior del descuento (incluyente).'),
(N'dim_tramo_descuento', N'orden', N'Orden de presentación.'),
(N'dim_tramo_descuento', N'fecha_carga', N'Fecha en que se insertó el registro.'),
-- dim_responsable
(N'dim_responsable', N'responsable_key', N'Clave sustituta; -1 = desconocido.'),
(N'dim_responsable', N'region', N'Clave de negocio: región comercial.'),
(N'dim_responsable', N'market', N'Mercado de la región.'),
(N'dim_responsable', N'responsable', N'Código anonimizado del gerente regional.'),
(N'dim_responsable', N'fecha_carga', N'Fecha en que se insertó el registro.'),
(N'dim_responsable', N'fecha_actualizacion', N'Fecha de la última sobrescritura SCD1.'),
-- dim_modelo_ml
(N'dim_modelo_ml', N'modelo_key', N'Clave sustituta; -1 = desconocido.'),
(N'dim_modelo_ml', N'codigo_modelo', N'Clave de negocio del modelo.'),
(N'dim_modelo_ml', N'nombre_modelo', N'Nombre del algoritmo.'),
(N'dim_modelo_ml', N'familia', N'Familia de técnica (series temporales, clasificación...).'),
(N'dim_modelo_ml', N'decision_id', N'Decisión de la matriz que apoya (D1..D6).'),
(N'dim_modelo_ml', N'notebook', N'Notebook de Python que lo entrena.'),
(N'dim_modelo_ml', N'parametros', N'Hiperparámetros finales elegidos.'),
(N'dim_modelo_ml', N'es_modelo_elegido', N'1 si es el modelo elegido para la decisión.'),
(N'dim_modelo_ml', N'fecha_entrenamiento', N'Fecha del último entrenamiento.'),
-- dim_segmento_rfm
(N'dim_segmento_rfm', N'segmento_rfm_key', N'Clave sustituta; -1 = sin segmento.'),
(N'dim_segmento_rfm', N'cluster_id', N'Número de cluster de K-Means.'),
(N'dim_segmento_rfm', N'nombre_segmento', N'Nombre de negocio del segmento.'),
(N'dim_segmento_rfm', N'descripcion', N'Perfil RFM del segmento.'),
(N'dim_segmento_rfm', N'accion_recomendada', N'Acción comercial recomendada para el segmento.'),
-- fact_ventas
(N'fact_ventas', N'venta_key', N'Clave sustituta del hecho.'),
(N'fact_ventas', N'row_id', N'Dimensión degenerada: identificador de la línea en la fuente.'),
(N'fact_ventas', N'order_id', N'Dimensión degenerada: código del pedido.'),
(N'fact_ventas', N'fecha_pedido_key', N'FK a dim_fecha (rol: fecha de pedido).'),
(N'fact_ventas', N'fecha_envio_key', N'FK a dim_fecha (rol: fecha de envío).'),
(N'fact_ventas', N'cliente_key', N'FK a dim_cliente.'),
(N'fact_ventas', N'producto_key', N'FK a dim_producto (versión vigente).'),
(N'fact_ventas', N'geografia_key', N'FK a dim_geografia.'),
(N'fact_ventas', N'modo_envio_key', N'FK a dim_modo_envio.'),
(N'fact_ventas', N'prioridad_key', N'FK a dim_prioridad.'),
(N'fact_ventas', N'tramo_descuento_key', N'FK a dim_tramo_descuento.'),
(N'fact_ventas', N'sales', N'Venta de la línea en USD (aditiva).'),
(N'fact_ventas', N'quantity', N'Unidades vendidas (aditiva).'),
(N'fact_ventas', N'discount', N'Descuento aplicado, 0 a 1 (no aditiva: promediar).'),
(N'fact_ventas', N'profit', N'Ganancia de la línea en USD (aditiva).'),
(N'fact_ventas', N'shipping_cost', N'Costo de envío de la línea en USD (aditiva).'),
(N'fact_ventas', N'dias_envio', N'Días entre pedido y envío.'),
(N'fact_ventas', N'margen_pct', N'Ganancia / venta x 100 (no aditiva).'),
(N'fact_ventas', N'es_devuelto', N'1 si el pedido de la línea fue devuelto.'),
(N'fact_ventas', N'es_perdida', N'1 si la línea tiene ganancia negativa.'),
(N'fact_ventas', N'fecha_carga', N'Fecha de carga.'),
-- fact_devoluciones
(N'fact_devoluciones', N'devolucion_key', N'Clave sustituta del hecho.'),
(N'fact_devoluciones', N'order_id', N'Dimensión degenerada: pedido devuelto.'),
(N'fact_devoluciones', N'region', N'Región donde se registró la devolución.'),
(N'fact_devoluciones', N'fecha_pedido_key', N'FK a dim_fecha (fecha del pedido).'),
(N'fact_devoluciones', N'cliente_key', N'FK a dim_cliente.'),
(N'fact_devoluciones', N'geografia_key', N'FK a dim_geografia.'),
(N'fact_devoluciones', N'responsable_key', N'FK a dim_responsable (gerente que responde por la región).'),
(N'fact_devoluciones', N'lineas_devueltas', N'Líneas del pedido devuelto.'),
(N'fact_devoluciones', N'unidades_devueltas', N'Unidades devueltas.'),
(N'fact_devoluciones', N'monto_devuelto', N'Venta revertida en USD.'),
(N'fact_devoluciones', N'ganancia_revertida', N'Ganancia que se pierde por la devolución.'),
(N'fact_devoluciones', N'costo_envio_perdido', N'Costo de envío no recuperable.'),
(N'fact_devoluciones', N'descuento_promedio', N'Descuento promedio del pedido devuelto.'),
(N'fact_devoluciones', N'fecha_carga', N'Fecha de carga.'),
-- fact_envios
(N'fact_envios', N'envio_key', N'Clave sustituta del hecho.'),
(N'fact_envios', N'order_id', N'Dimensión degenerada: pedido.'),
(N'fact_envios', N'region', N'Región del despacho.'),
(N'fact_envios', N'fecha_pedido_key', N'FK a dim_fecha (fecha de pedido).'),
(N'fact_envios', N'fecha_envio_key', N'FK a dim_fecha (fecha de envío).'),
(N'fact_envios', N'cliente_key', N'FK a dim_cliente.'),
(N'fact_envios', N'geografia_key', N'FK a dim_geografia.'),
(N'fact_envios', N'modo_envio_key', N'FK a dim_modo_envio.'),
(N'fact_envios', N'prioridad_key', N'FK a dim_prioridad.'),
(N'fact_envios', N'lineas_pedido', N'Líneas del pedido.'),
(N'fact_envios', N'total_unidades', N'Unidades del pedido.'),
(N'fact_envios', N'ventas_pedido', N'Venta total del pedido en USD.'),
(N'fact_envios', N'costo_envio_total', N'Costo de envío total del pedido en USD.'),
(N'fact_envios', N'ratio_envio_venta_pct', N'Costo de envío / venta x 100.'),
(N'fact_envios', N'dias_envio', N'Días entre pedido y envío.'),
(N'fact_envios', N'sla_dias_objetivo', N'SLA objetivo del modo de envío (días).'),
(N'fact_envios', N'sla_cumplido', N'1 si dias_envio <= sla_dias_objetivo.'),
(N'fact_envios', N'es_devuelto', N'1 si el pedido fue devuelto.'),
(N'fact_envios', N'fecha_carga', N'Fecha de carga.'),
-- fact_ventas_mensual
(N'fact_ventas_mensual', N'ventas_mensual_key', N'Clave sustituta del hecho.'),
(N'fact_ventas_mensual', N'fecha_mes_key', N'FK a dim_fecha (primer día del mes).'),
(N'fact_ventas_mensual', N'mercado_key', N'FK a dim_mercado.'),
(N'fact_ventas_mensual', N'categoria_key', N'FK a dim_categoria.'),
(N'fact_ventas_mensual', N'segmento_key', N'FK a dim_segmento.'),
(N'fact_ventas_mensual', N'lineas_venta', N'Líneas de venta del mes (aditiva).'),
(N'fact_ventas_mensual', N'pedidos', N'Pedidos distintos (no aditiva entre categorías o segmentos).'),
(N'fact_ventas_mensual', N'unidades', N'Unidades vendidas (aditiva).'),
(N'fact_ventas_mensual', N'ventas', N'Ventas en USD (aditiva).'),
(N'fact_ventas_mensual', N'ganancia', N'Ganancia en USD (aditiva).'),
(N'fact_ventas_mensual', N'costo_envio', N'Costo de envío en USD (aditiva).'),
(N'fact_ventas_mensual', N'descuento_promedio', N'Descuento promedio (no aditiva).'),
(N'fact_ventas_mensual', N'lineas_con_perdida', N'Líneas con ganancia negativa (aditiva).'),
(N'fact_ventas_mensual', N'lineas_devueltas', N'Líneas devueltas (aditiva).'),
(N'fact_ventas_mensual', N'fecha_carga', N'Fecha de carga.'),
-- fact_pronostico_ventas
(N'fact_pronostico_ventas', N'pronostico_key', N'Clave sustituta del hecho.'),
(N'fact_pronostico_ventas', N'fecha_mes_key', N'FK a dim_fecha (primer día del mes pronosticado).'),
(N'fact_pronostico_ventas', N'modelo_key', N'FK a dim_modelo_ml.'),
(N'fact_pronostico_ventas', N'tipo_periodo', N'Entrenamiento, Prueba (evaluación) o Futuro.'),
(N'fact_pronostico_ventas', N'venta_real', N'Venta real del mes (NULL en meses futuros).'),
(N'fact_pronostico_ventas', N'venta_pronosticada', N'Venta estimada por el modelo.'),
(N'fact_pronostico_ventas', N'limite_inferior', N'Límite inferior del intervalo de predicción del 95 %.'),
(N'fact_pronostico_ventas', N'limite_superior', N'Límite superior del intervalo de predicción del 95 %.'),
(N'fact_pronostico_ventas', N'error_absoluto', N'|real - pronóstico| cuando hay valor real.'),
(N'fact_pronostico_ventas', N'fecha_ejecucion', N'Fecha en que se ejecutó el notebook.'),
-- fact_evaluacion_modelo
(N'fact_evaluacion_modelo', N'evaluacion_key', N'Clave sustituta del hecho.'),
(N'fact_evaluacion_modelo', N'modelo_key', N'FK a dim_modelo_ml.'),
(N'fact_evaluacion_modelo', N'metrica', N'Nombre de la métrica (MAE, RMSE, MAPE, F1, silueta...).'),
(N'fact_evaluacion_modelo', N'conjunto', N'Conjunto de datos donde se midió.'),
(N'fact_evaluacion_modelo', N'valor', N'Valor de la métrica.'),
(N'fact_evaluacion_modelo', N'fecha_ejecucion', N'Fecha en que se ejecutó el notebook.'),
-- fact_segmentos_clientes
(N'fact_segmentos_clientes', N'segmento_cliente_key', N'Clave sustituta del hecho.'),
(N'fact_segmentos_clientes', N'cliente_key', N'FK a dim_cliente.'),
(N'fact_segmentos_clientes', N'segmento_rfm_key', N'FK a dim_segmento_rfm.'),
(N'fact_segmentos_clientes', N'modelo_key', N'FK a dim_modelo_ml.'),
(N'fact_segmentos_clientes', N'recency_dias', N'Días desde la última compra hasta la última fecha del histórico.'),
(N'fact_segmentos_clientes', N'frequency_pedidos', N'Pedidos distintos del cliente.'),
(N'fact_segmentos_clientes', N'monetary_ventas', N'Ventas acumuladas del cliente en USD.'),
(N'fact_segmentos_clientes', N'ganancia_total', N'Ganancia acumulada del cliente en USD.'),
(N'fact_segmentos_clientes', N'distancia_centroide', N'Distancia al centroide de su cluster (espacio estandarizado).'),
(N'fact_segmentos_clientes', N'fecha_ejecucion', N'Fecha en que se ejecutó el notebook.'),
-- fact_riesgo_perdida
(N'fact_riesgo_perdida', N'riesgo_key', N'Clave sustituta del hecho.'),
(N'fact_riesgo_perdida', N'row_id', N'Dimensión degenerada: línea de pedido (enlaza con fact_ventas).'),
(N'fact_riesgo_perdida', N'fecha_pedido_key', N'FK a dim_fecha.'),
(N'fact_riesgo_perdida', N'producto_key', N'FK a dim_producto.'),
(N'fact_riesgo_perdida', N'geografia_key', N'FK a dim_geografia.'),
(N'fact_riesgo_perdida', N'tramo_descuento_key', N'FK a dim_tramo_descuento.'),
(N'fact_riesgo_perdida', N'modelo_key', N'FK a dim_modelo_ml.'),
(N'fact_riesgo_perdida', N'conjunto', N'Entrenamiento o Prueba (partición temporal).'),
(N'fact_riesgo_perdida', N'perdida_real', N'1 si la línea tuvo pérdida.'),
(N'fact_riesgo_perdida', N'perdida_predicha', N'1 si el modelo predice pérdida.'),
(N'fact_riesgo_perdida', N'prob_perdida', N'Probabilidad estimada de pérdida (0 a 1).'),
(N'fact_riesgo_perdida', N'nivel_riesgo', N'Bajo (<0,3), Medio (0,3-0,6) o Alto (>0,6).'),
(N'fact_riesgo_perdida', N'fecha_ejecucion', N'Fecha en que se ejecutó el notebook.'),
-- fact_pca_paises
(N'fact_pca_paises', N'pca_pais_key', N'Clave sustituta del hecho.'),
(N'fact_pca_paises', N'pais_key', N'FK a dim_pais.'),
(N'fact_pca_paises', N'modelo_key', N'FK a dim_modelo_ml.'),
(N'fact_pca_paises', N'pc1', N'Coordenada en el componente principal 1.'),
(N'fact_pca_paises', N'pc2', N'Coordenada en el componente principal 2.'),
(N'fact_pca_paises', N'pc3', N'Coordenada en el componente principal 3.'),
(N'fact_pca_paises', N'perfil_pais', N'Perfil del país según el cuadrante PC1/PC2.'),
(N'fact_pca_paises', N'ventas_totales', N'Ventas totales del país en USD.'),
(N'fact_pca_paises', N'margen_pct', N'Margen del país en %.'),
(N'fact_pca_paises', N'fecha_ejecucion', N'Fecha en que se ejecutó el notebook.');

-- Aplicar propiedades extendidas (add o update) a tablas y columnas existentes
DECLARE @t SYSNAME, @c SYSNAME, @d NVARCHAR(1000);

DECLARE cur_t CURSOR LOCAL FAST_FORWARD FOR
    SELECT tabla, descripcion FROM #dic_tabla WHERE OBJECT_ID(N'gold.' + tabla, N'U') IS NOT NULL;
OPEN cur_t;
FETCH NEXT FROM cur_t INTO @t, @d;
WHILE @@FETCH_STATUS = 0
BEGIN
    IF EXISTS (SELECT 1 FROM sys.extended_properties
               WHERE major_id = OBJECT_ID(N'gold.' + @t) AND minor_id = 0 AND name = N'MS_Description')
        EXEC sys.sp_updateextendedproperty N'MS_Description', @d, N'SCHEMA', N'gold', N'TABLE', @t;
    ELSE
        EXEC sys.sp_addextendedproperty    N'MS_Description', @d, N'SCHEMA', N'gold', N'TABLE', @t;
    FETCH NEXT FROM cur_t INTO @t, @d;
END;
CLOSE cur_t; DEALLOCATE cur_t;

DECLARE cur_c CURSOR LOCAL FAST_FORWARD FOR
    SELECT tabla, columna, descripcion FROM #dic_col
    WHERE COL_LENGTH(N'gold.' + tabla, columna) IS NOT NULL;
OPEN cur_c;
FETCH NEXT FROM cur_c INTO @t, @c, @d;
WHILE @@FETCH_STATUS = 0
BEGIN
    IF EXISTS (SELECT 1 FROM sys.extended_properties
               WHERE major_id = OBJECT_ID(N'gold.' + @t)
                 AND minor_id = COLUMNPROPERTY(OBJECT_ID(N'gold.' + @t), @c, 'ColumnId')
                 AND name = N'MS_Description')
        EXEC sys.sp_updateextendedproperty N'MS_Description', @d, N'SCHEMA', N'gold', N'TABLE', @t, N'COLUMN', @c;
    ELSE
        EXEC sys.sp_addextendedproperty    N'MS_Description', @d, N'SCHEMA', N'gold', N'TABLE', @t, N'COLUMN', @c;
    FETCH NEXT FROM cur_c INTO @t, @c, @d;
END;
CLOSE cur_c; DEALLOCATE cur_c;
GO

CREATE OR ALTER VIEW gold.vw_diccionario_datos
AS
SELECT
    CASE WHEN t.name LIKE N'dim[_]%' THEN N'Dimensión' ELSE N'Hecho' END       AS tipo_tabla,
    t.name                                                                      AS tabla,
    CAST(ept.value AS NVARCHAR(1000))                                           AS descripcion_tabla,
    c.column_id                                                                 AS orden,
    c.name                                                                      AS columna,
    UPPER(ty.name) +
        CASE
            WHEN ty.name IN (N'nvarchar', N'nchar')
                THEN N'(' + CASE WHEN c.max_length = -1 THEN N'MAX' ELSE CAST(c.max_length / 2 AS NVARCHAR(10)) END + N')'
            WHEN ty.name IN (N'varchar', N'char')
                THEN N'(' + CASE WHEN c.max_length = -1 THEN N'MAX' ELSE CAST(c.max_length AS NVARCHAR(10)) END + N')'
            WHEN ty.name IN (N'decimal', N'numeric')
                THEN N'(' + CAST(c.precision AS NVARCHAR(5)) + N',' + CAST(c.scale AS NVARCHAR(5)) + N')'
            ELSE N''
        END                                                                     AS tipo_dato,
    CASE WHEN c.is_nullable = 1 THEN N'Sí' ELSE N'No' END                       AS admite_nulos,
    CASE
        WHEN pk.column_id IS NOT NULL THEN N'PK'
        WHEN fk.parent_column_id IS NOT NULL THEN N'FK -> ' + OBJECT_NAME(fk.referenced_object_id)
        ELSE N''
    END                                                                         AS clave,
    CAST(epc.value AS NVARCHAR(1000))                                           AS descripcion_columna
FROM sys.tables t
JOIN sys.columns c  ON c.object_id = t.object_id
JOIN sys.types ty   ON ty.user_type_id = c.user_type_id
LEFT JOIN sys.extended_properties ept
       ON ept.major_id = t.object_id AND ept.minor_id = 0 AND ept.name = N'MS_Description'
LEFT JOIN sys.extended_properties epc
       ON epc.major_id = t.object_id AND epc.minor_id = c.column_id AND epc.name = N'MS_Description'
LEFT JOIN (
    SELECT ic.object_id, ic.column_id
    FROM sys.indexes i
    JOIN sys.index_columns ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id
    WHERE i.is_primary_key = 1
) pk ON pk.object_id = t.object_id AND pk.column_id = c.column_id
LEFT JOIN sys.foreign_key_columns fk
       ON fk.parent_object_id = t.object_id AND fk.parent_column_id = c.column_id
WHERE t.schema_id = SCHEMA_ID(N'gold');
GO

-- Comprobación: columnas de Oro sin descripción (debe devolver 0 filas)
SELECT tabla, columna
FROM gold.vw_diccionario_datos
WHERE descripcion_columna IS NULL;
GO
