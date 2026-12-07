"""Genera el proyecto Power BI (PBIP) del DW_Dinamita: modelo semántico (model.bim) conectado SOLO a la capa Oro
e informe en formato PBIR con 8 páginas (resumen, D1-D6 y evaluación de modelos).

Uso (desde la raíz del repositorio, con el entorno .venv activo y la base DW_Dinamita cargada):
    python powerbi/generar_pbip.py [repo] [nombre] [carpeta_BaseThemes]
Si no se indica la carpeta de temas, se busca el tema base CY24SU10.json en la instalación de Power BI Desktop."""
import glob, json, os, shutil, sys, uuid
from pathlib import Path

import pandas as pd
import sqlalchemy as sa

REPO = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1]
NOMBRE = sys.argv[2] if len(sys.argv) > 2 else "INF432_PF_Dinamita_Informes"
TEMA = "CY24SU10"
if len(sys.argv) > 3:
    TEMA_ORIGEN = Path(sys.argv[3])
else:
    patrones = ["C:/Program Files/Microsoft Power BI Desktop/bin/**/BaseThemes",
                os.path.expandvars("%ProgramFiles%/WindowsApps/Microsoft.MicrosoftPowerBIDesktop*/bin/**/BaseThemes")]
    candidatos = [c for pat in patrones for c in glob.glob(pat, recursive=True) if Path(c, TEMA + ".json").exists()]
    if not candidatos:
        sys.exit("No se encontró el tema base de Power BI; indique la carpeta BaseThemes como tercer argumento.")
    TEMA_ORIGEN = Path(candidatos[0])
SALIDA = REPO / "powerbi"

sys.path.insert(0, str(REPO / "mineria"))
from conexion import ENGINE  # noqa: E402

# ----------------------------------------------------------------------------------------------------------------
# 1. Metadatos de la capa Oro (columnas + descripciones del diccionario de datos)
# ----------------------------------------------------------------------------------------------------------------
dic = pd.read_sql(sa.text("""
SELECT tipo_tabla, tabla, descripcion_tabla, orden, columna, tipo_dato, descripcion_columna
FROM gold.vw_diccionario_datos ORDER BY tabla, orden"""), ENGINE)
fks = pd.read_sql(sa.text("""
SELECT OBJECT_NAME(fk.parent_object_id) AS hecho, cp.name AS col_hecho,
       OBJECT_NAME(fk.referenced_object_id) AS dim, cr.name AS col_dim
FROM sys.foreign_key_columns fk
JOIN sys.columns cp ON cp.object_id = fk.parent_object_id AND cp.column_id = fk.parent_column_id
JOIN sys.columns cr ON cr.object_id = fk.referenced_object_id AND cr.column_id = fk.referenced_column_id
WHERE OBJECT_SCHEMA_NAME(fk.parent_object_id) = 'gold' ORDER BY 1, 2"""), ENGINE)

EXCLUIR = {"fecha_carga", "fecha_actualizacion"}
TIPOS = {"int": "int64", "smallint": "int64", "tinyint": "int64", "bigint": "int64", "nvarchar": "string",
         "varchar": "string", "char": "string", "nchar": "string", "decimal": "double", "float": "double",
         "date": "dateTime", "datetime2": "dateTime", "datetime": "dateTime", "bit": "boolean"}

ORDENAR_POR = {("dim_fecha", "nombre_mes"): "mes", ("dim_fecha", "nombre_dia"): "dia_semana",
               ("dim_modo_envio", "modo_envio_es"): "orden", ("dim_modo_envio", "ship_mode"): "orden",
               ("dim_prioridad", "prioridad_es"): "orden", ("dim_prioridad", "order_priority"): "orden",
               ("dim_tramo_descuento", "tramo"): "orden", ("dim_tramo_descuento", "codigo_tramo"): "orden"}


def tipo_base(t):
    return t.split("(")[0].strip().lower()


def columna_modelo(tabla, fila):
    nombre, tipo = fila.columna, TIPOS[tipo_base(fila.tipo_dato)]
    es_hecho = tabla.startswith("fact_")
    es_clave = nombre.endswith("_key")
    col = {"name": nombre, "dataType": tipo, "sourceColumn": nombre,
           "description": fila.descripcion_columna or "",
           "summarizeBy": "sum" if (es_hecho and tipo in ("int64", "double") and not es_clave
                                    and nombre not in ("row_id", "dias_envio", "sla_dias_objetivo"))
           else "none",
           "annotations": [{"name": "SummarizationSetBy", "value": "Automatic"}]}
    if es_clave:
        col["isHidden"] = True
    if tipo == "dateTime":
        col["formatString"] = "dd/mm/yyyy"
    elif tipo == "double":
        col["formatString"] = "#,0.00"
    elif tipo == "int64" and not es_clave:
        col["formatString"] = "0"
    if (tabla, nombre) in ORDENAR_POR:
        col["sortByColumn"] = ORDENAR_POR[(tabla, nombre)]
    if tabla == "dim_pais" and nombre == "country":
        col["dataCategory"] = "Country"
    if tabla == "dim_geografia" and nombre == "city":
        col["dataCategory"] = "City"
    return col


# ----------------------------------------------------------------------------------------------------------------
# 2. Medidas DAX propias (agrupadas por carpeta = decisión)
# ----------------------------------------------------------------------------------------------------------------
MON, PCT, ENT, DEC = "\\$#,0;-\\$#,0;\\$#,0", "0.0%;-0.0%;0.0%", "#,0", "#,0.00"


def M(nombre, expr, fmt, carpeta, desc):
    return {"name": nombre, "expression": expr.strip().split("\n"), "formatString": fmt,
            "displayFolder": carpeta, "description": desc}


MEDIDAS = {
    "fact_ventas": [
        M("Ventas", "SUM ( fact_ventas[sales] )", MON, "Ventas", "Suma del monto vendido (USD)."),
        M("Ganancia", "SUM ( fact_ventas[profit] )", MON, "Ventas", "Suma de la ganancia (USD)."),
        M("Margen %", "DIVIDE ( [Ganancia], [Ventas] )", PCT, "Ventas", "Ganancia / Ventas."),
        M("Pedidos", "DISTINCTCOUNT ( fact_ventas[order_id] )", ENT, "Ventas", "Pedidos distintos."),
        M("Clientes activos", "DISTINCTCOUNT ( fact_ventas[cliente_key] )", ENT, "Ventas",
          "Clientes distintos que compraron en el contexto."),
        M("Unidades", "SUM ( fact_ventas[quantity] )", ENT, "Ventas", "Unidades vendidas."),
        M("Ticket medio", "DIVIDE ( [Ventas], [Pedidos] )", MON, "Ventas", "Venta promedio por pedido."),
        M("Ventas año anterior", "CALCULATE ( [Ventas], SAMEPERIODLASTYEAR ( dim_fecha[fecha] ), ALL ( dim_fecha ) )", MON, "Ventas",
          "Ventas del mismo período del año anterior (inteligencia de tiempo)."),
        M("Crecimiento interanual %", "DIVIDE ( [Ventas] - [Ventas año anterior], [Ventas año anterior] )", PCT,
          "Ventas", "Variación de ventas frente al mismo período del año anterior (usar con un año o mes en contexto)."),
        M("Crecimiento vs. año anterior %", """
VAR ultimo =
    MAXX ( FILTER ( VALUES ( dim_fecha[anio] ), NOT ISBLANK ( [Ventas] ) ), dim_fecha[anio] )
VAR actual = CALCULATE ( [Ventas], dim_fecha[anio] = ultimo )
VAR anterior = CALCULATE ( [Ventas], dim_fecha[anio] = ultimo - 1 )
RETURN
    DIVIDE ( actual - anterior, anterior )""", PCT, "Ventas",
          "Ventas del último año con ventas en el contexto frente al año anterior (sin filtro de año: 2015 vs. 2014)."),
        M("Ventas acumuladas del año", "TOTALYTD ( [Ventas], dim_fecha[fecha], ALL ( dim_fecha ) )", MON, "Ventas",
          "Ventas acumuladas desde el 1 de enero."),
        M("Descuento medio %", "AVERAGE ( fact_ventas[discount] )", PCT, "D3 Descuentos",
          "Descuento promedio por línea de venta."),
        M("Líneas de venta", "COUNTROWS ( fact_ventas )", ENT, "D3 Descuentos", "Número de líneas de venta."),
        M("Líneas con pérdida", "CALCULATE ( COUNTROWS ( fact_ventas ), fact_ventas[es_perdida] = TRUE () )", ENT,
          "D3 Descuentos", "Líneas con ganancia negativa."),
        M("Tasa de pérdida %", "DIVIDE ( [Líneas con pérdida] + 0, [Líneas de venta] )", PCT, "D3 Descuentos",
          "KPI D3: líneas con ganancia < 0 / líneas de venta."),
        M("Pérdida generada", "-CALCULATE ( SUM ( fact_ventas[profit] ), fact_ventas[profit] < 0 )", MON,
          "D3 Descuentos", "Monto de ganancia perdido en las líneas con pérdida (positivo)."),
        M("Ranking de mercado por ventas",
          "IF ( HASONEVALUE ( dim_geografia[market] ) && NOT ISBLANK ( [Ventas] ), RANKX ( ALL ( dim_geografia[market] ), [Ventas] ) )", ENT,
          "Ventas", "Posición del mercado según ventas."),
    ],
    "fact_devoluciones": [
        M("Monto devuelto", "SUM ( fact_devoluciones[monto_devuelto] )", MON, "D4 Devoluciones",
          "Monto de venta de los pedidos devueltos."),
        M("Pedidos devueltos", "DISTINCTCOUNT ( fact_devoluciones[order_id] )", ENT, "D4 Devoluciones",
          "Pedidos distintos con devolución."),
        M("Ganancia revertida", "SUM ( fact_devoluciones[ganancia_revertida] )", MON, "D4 Devoluciones",
          "Ganancia que se pierde por las devoluciones."),
        M("Tasa de devolución %", "DIVIDE ( [Monto devuelto], [Ventas] )", PCT, "D4 Devoluciones",
          "KPI D4: monto devuelto / ventas."),
        M("Tasa de pedidos devueltos %", "DIVIDE ( [Pedidos devueltos], [Pedidos] )", PCT, "D4 Devoluciones",
          "Pedidos devueltos / pedidos."),
    ],
    "fact_envios": [
        M("Envíos", "COUNTROWS ( fact_envios )", ENT, "D5 Logística", "Envíos (pedido x región)."),
        M("Envíos a tiempo", "CALCULATE ( COUNTROWS ( fact_envios ), fact_envios[sla_cumplido] = TRUE () )", ENT,
          "D5 Logística", "Envíos con días de envío <= SLA del modo de envío."),
        M("Cumplimiento SLA %", "DIVIDE ( [Envíos a tiempo], [Envíos] )", PCT, "D5 Logística",
          "KPI D5: envíos a tiempo / envíos."),
        M("Días de envío promedio", "AVERAGE ( fact_envios[dias_envio] )", DEC, "D5 Logística",
          "Días promedio entre pedido y envío."),
        M("Costo de envío total", "SUM ( fact_envios[costo_envio_total] )", MON, "D5 Logística",
          "Costo de envío (USD)."),
        M("Costo envío / venta %", "DIVIDE ( [Costo de envío total], SUM ( fact_envios[ventas_pedido] ) )", PCT,
          "D5 Logística", "Costo de envío / venta del pedido."),
    ],
    "fact_ventas_mensual": [
        M("Venta real mensual", "SUM ( fact_ventas_mensual[ventas] )", MON, "D1 Pronóstico",
          "Ventas reales agregadas por mes (serie pronosticada)."),
        M("Ventas reales 2015", "CALCULATE ( [Venta real mensual], dim_fecha[anio] = 2015 )", MON, "D1 Pronóstico",
          "Ventas reales del último año completo."),
    ],
    "fact_pronostico_ventas": [
        M("Pronóstico", """
VAR elegido =
    CALCULATE (
        SUM ( fact_pronostico_ventas[venta_pronosticada] ),
        dim_modelo_ml[es_modelo_elegido] = TRUE (),
        dim_modelo_ml[decision_id] = "D1"
    )
RETURN
    IF (
        HASONEVALUE ( dim_modelo_ml[modelo_key] ),
        SUM ( fact_pronostico_ventas[venta_pronosticada] ),
        elegido
    )""", MON, "D1 Pronóstico",
          "Pronóstico del modelo seleccionado; si no hay selección, el del modelo elegido (menor MAPE)."),
        M("Límite inferior IC95", """
VAR elegido =
    CALCULATE (
        SUM ( fact_pronostico_ventas[limite_inferior] ),
        dim_modelo_ml[es_modelo_elegido] = TRUE (),
        dim_modelo_ml[decision_id] = "D1"
    )
RETURN
    IF ( HASONEVALUE ( dim_modelo_ml[modelo_key] ), SUM ( fact_pronostico_ventas[limite_inferior] ), elegido )""",
          MON, "D1 Pronóstico", "Límite inferior del intervalo del 95 %."),
        M("Límite superior IC95", """
VAR elegido =
    CALCULATE (
        SUM ( fact_pronostico_ventas[limite_superior] ),
        dim_modelo_ml[es_modelo_elegido] = TRUE (),
        dim_modelo_ml[decision_id] = "D1"
    )
RETURN
    IF ( HASONEVALUE ( dim_modelo_ml[modelo_key] ), SUM ( fact_pronostico_ventas[limite_superior] ), elegido )""",
          MON, "D1 Pronóstico", "Límite superior del intervalo del 95 %."),
        M("Pronóstico 2016", 'CALCULATE ( [Pronóstico], fact_pronostico_ventas[tipo_periodo] = "Futuro" )', MON,
          "D1 Pronóstico", "Venta total pronosticada para 2016."),
        M("Crecimiento esperado 2016 %",
          "DIVIDE ( [Pronóstico 2016] - [Ventas reales 2015], [Ventas reales 2015] )", PCT, "D1 Pronóstico",
          "Pronóstico 2016 frente a la venta real de 2015."),
        M("MAPE prueba %", """
AVERAGEX (
    FILTER (
        fact_pronostico_ventas,
        fact_pronostico_ventas[tipo_periodo] = "Prueba"
            && NOT ISBLANK ( fact_pronostico_ventas[venta_real] )
    ),
    DIVIDE ( fact_pronostico_ventas[error_absoluto], fact_pronostico_ventas[venta_real] )
)""", PCT, "D1 Pronóstico", "KPI D1: promedio de |real - pronóstico| / real en 2015 (prueba)."),
        M("MAPE del modelo elegido",
          'CALCULATE ( [MAPE prueba %], REMOVEFILTERS ( dim_modelo_ml ), dim_modelo_ml[es_modelo_elegido] = TRUE (), '
          'dim_modelo_ml[decision_id] = "D1" )',
          PCT, "D1 Pronóstico", "MAPE en prueba del modelo elegido."),
        M("Modelo elegido",
          'VAR nombre = CALCULATE ( SELECTEDVALUE ( dim_modelo_ml[nombre_modelo] ), REMOVEFILTERS ( dim_modelo_ml ), '
          'dim_modelo_ml[es_modelo_elegido] = TRUE (), '
          'dim_modelo_ml[decision_id] = "D1" ) RETURN LEFT ( nombre, SEARCH ( " (", nombre & " (" ) - 1 )', "",
          "D1 Pronóstico", "Modelo con menor MAPE en 2015 (nombre corto)."),
    ],
    "fact_evaluacion_modelo": [
        M("Valor de la métrica", "SUM ( fact_evaluacion_modelo[valor] )", DEC, "Modelos",
          "Valor de la métrica de evaluación."),
        M("F1 del árbol (prueba)", 'CALCULATE ( [Valor de la métrica], dim_modelo_ml[codigo_modelo] = "ARBOL_PERDIDA", '
          'fact_evaluacion_modelo[metrica] = "F1", fact_evaluacion_modelo[conjunto] = "Prueba" )', "0.000",
          "Modelos", "F1 del árbol de decisión en 2015."),
        M("AUC del árbol (prueba)", 'CALCULATE ( [Valor de la métrica], dim_modelo_ml[codigo_modelo] = "ARBOL_PERDIDA", '
          'fact_evaluacion_modelo[metrica] = "ROC_AUC", fact_evaluacion_modelo[conjunto] = "Prueba" )', "0.000",
          "Modelos", "Área bajo la curva ROC del árbol en 2015."),
        M("Silueta K-Means", 'CALCULATE ( [Valor de la métrica], dim_modelo_ml[codigo_modelo] = "KMEANS_RFM", '
          'fact_evaluacion_modelo[metrica] = "Silueta" )', "0.000", "Modelos", "Coeficiente de silueta (k = 4)."),
        M("Davies-Bouldin K-Means", 'CALCULATE ( [Valor de la métrica], dim_modelo_ml[codigo_modelo] = "KMEANS_RFM", '
          'fact_evaluacion_modelo[metrica] = "Davies_Bouldin" )', "0.000", "Modelos",
          "Índice de Davies-Bouldin (menor es mejor)."),
        M("Varianza explicada 3 CP %", 'DIVIDE ( CALCULATE ( [Valor de la métrica], dim_modelo_ml[codigo_modelo] = '
          '"PCA_PAISES", fact_evaluacion_modelo[metrica] = "Varianza_acumulada_3PC_%" ), 100 )', PCT, "Modelos",
          "Varianza acumulada de los 3 componentes principales."),
    ],
    "fact_segmentos_clientes": [
        M("Clientes segmentados", "COUNTROWS ( fact_segmentos_clientes )", ENT, "D2 Segmentos",
          "Clientes asignados a un segmento RFM."),
        M("% de clientes", "DIVIDE ( [Clientes segmentados], CALCULATE ( [Clientes segmentados], "
          "ALL ( dim_segmento_rfm ) ) )", PCT, "D2 Segmentos", "Participación del segmento en los clientes."),
        M("Ventas de los clientes", "SUM ( fact_segmentos_clientes[monetary_ventas] )", MON, "D2 Segmentos",
          "Ventas históricas de los clientes del segmento."),
        M("% de ventas", "DIVIDE ( [Ventas de los clientes], CALCULATE ( [Ventas de los clientes], "
          "ALL ( dim_segmento_rfm ) ) )", PCT, "D2 Segmentos", "Participación del segmento en las ventas."),
        M("Ganancia de los clientes", "SUM ( fact_segmentos_clientes[ganancia_total] )", MON, "D2 Segmentos",
          "Ganancia histórica de los clientes del segmento."),
        M("Recencia media (días)", "AVERAGE ( fact_segmentos_clientes[recency_dias] )", "#,0", "D2 Segmentos",
          "Días promedio desde la última compra."),
        M("Frecuencia media (pedidos)", "AVERAGE ( fact_segmentos_clientes[frequency_pedidos] )", DEC,
          "D2 Segmentos", "Pedidos promedio por cliente."),
        M("Monto medio por cliente", "AVERAGE ( fact_segmentos_clientes[monetary_ventas] )", MON, "D2 Segmentos",
          "Venta histórica promedio por cliente."),
        M("Tasa de recompra %", "DIVIDE ( CALCULATE ( COUNTROWS ( fact_segmentos_clientes ), "
          "fact_segmentos_clientes[frequency_pedidos] >= 2 ), [Clientes segmentados] )", PCT, "D2 Segmentos",
          "KPI D2: clientes con 2 o más pedidos / clientes."),
    ],
    "fact_riesgo_perdida": [
        M("Líneas evaluadas 2015", 'CALCULATE ( COUNTROWS ( fact_riesgo_perdida ), '
          'fact_riesgo_perdida[conjunto] = "Prueba" )', ENT, "D3 Descuentos",
          "Líneas de 2015 clasificadas por el árbol (no vistas en el entrenamiento)."),
        M("Prob. media de pérdida", 'CALCULATE ( AVERAGE ( fact_riesgo_perdida[prob_perdida] ), '
          'fact_riesgo_perdida[conjunto] = "Prueba" )', PCT, "D3 Descuentos",
          "Probabilidad media de pérdida estimada por el árbol (2015)."),
        M("Pérdida real 2015 %", 'DIVIDE ( CALCULATE ( COUNTROWS ( fact_riesgo_perdida ), '
          'fact_riesgo_perdida[conjunto] = "Prueba", fact_riesgo_perdida[perdida_real] = TRUE () ), '
          '[Líneas evaluadas 2015] )', PCT, "D3 Descuentos", "Líneas de 2015 que realmente perdieron dinero."),
        M("Líneas en riesgo alto", 'CALCULATE ( [Líneas evaluadas 2015], fact_riesgo_perdida[nivel_riesgo] = '
          '"Alto" )', ENT, "D3 Descuentos", "Líneas de 2015 con riesgo alto según el árbol."),
        M("Precisión del árbol %", 'DIVIDE ( CALCULATE ( COUNTROWS ( fact_riesgo_perdida ), fact_riesgo_perdida'
          '[conjunto] = "Prueba", fact_riesgo_perdida[perdida_real] = TRUE (), fact_riesgo_perdida'
          '[perdida_predicha] = TRUE () ), CALCULATE ( COUNTROWS ( fact_riesgo_perdida ), fact_riesgo_perdida'
          '[conjunto] = "Prueba", fact_riesgo_perdida[perdida_predicha] = TRUE () ) )', PCT, "D3 Descuentos",
          "De las líneas que el árbol marca como pérdida, cuántas lo fueron."),
        M("Sensibilidad del árbol %", 'DIVIDE ( CALCULATE ( COUNTROWS ( fact_riesgo_perdida ), fact_riesgo_perdida'
          '[conjunto] = "Prueba", fact_riesgo_perdida[perdida_real] = TRUE (), fact_riesgo_perdida'
          '[perdida_predicha] = TRUE () ), CALCULATE ( COUNTROWS ( fact_riesgo_perdida ), fact_riesgo_perdida'
          '[conjunto] = "Prueba", fact_riesgo_perdida[perdida_real] = TRUE () ) )', PCT, "D3 Descuentos",
          "De las líneas con pérdida real, cuántas detectó el árbol."),
    ],
    "fact_pca_paises": [
        M("Países analizados", "COUNTROWS ( fact_pca_paises )", ENT, "D6 Países", "Países proyectados en el PCA."),
        M("Eje escala (PC2)", 'CALCULATE ( SUM ( fact_pca_paises[pc2] ), KEEPFILTERS ( NOT CONTAINSSTRING ( '
          'fact_pca_paises[perfil_pais], "Muestra insuficiente" ) ) )', DEC, "D6 Países",
          "Coordenada en el eje de escala del mercado (ventas y pedidos)."),
        M("Eje rentabilidad (PC1)", 'CALCULATE ( SUM ( fact_pca_paises[pc1] ), KEEPFILTERS ( NOT CONTAINSSTRING ( '
          'fact_pca_paises[perfil_pais], "Muestra insuficiente" ) ) )', DEC, "D6 Países",
          "Coordenada en el eje rentabilidad vs. descuento (positivo = rentable)."),
        M("Ventas del país", "SUM ( fact_pca_paises[ventas_totales] )", MON, "D6 Países",
          "Ventas históricas del país."),
        M("Margen del país %", "DIVIDE ( SUMX ( fact_pca_paises, fact_pca_paises[ventas_totales] * "
          "fact_pca_paises[margen_pct] / 100 ), SUM ( fact_pca_paises[ventas_totales] ) )", PCT, "D6 Países",
          "KPI D6: ganancia / ventas del país (ponderado por ventas si hay varios países)."),
    ],
}

# ----------------------------------------------------------------------------------------------------------------
# 3. Modelo semántico (TMSL)
# ----------------------------------------------------------------------------------------------------------------
tablas = []
for tabla, g in dic.groupby("tabla", sort=False):
    cols = [columna_modelo(tabla, f) for f in g.itertuples() if f.columna not in EXCLUIR]
    lista = ", ".join(f'"{c["name"]}"' for c in cols)
    m = ["let",
         "    Origen = Sql.Database(Servidor, BaseDatos),",
         f'    Tabla = Origen{{[Schema = "gold", Item = "{tabla}"]}}[Data],',
         f"    Columnas = Table.SelectColumns(Tabla, {{{lista}}})",
         "in",
         "    Columnas"]
    t = {"name": tabla, "description": g.descripcion_tabla.iloc[0] or "", "columns": cols,
         "partitions": [{"name": tabla, "mode": "import", "source": {"type": "m", "expression": m}}],
         "annotations": [{"name": "PBI_ResultType", "value": "Table"}]}
    if tabla in MEDIDAS:
        t["measures"] = MEDIDAS[tabla]
    tablas.append(t)

INACTIVAS = {("fact_ventas", "fecha_envio_key"), ("fact_envios", "fecha_envio_key")}
relaciones = []
for f in fks.itertuples():
    r = {"name": str(uuid.uuid5(uuid.NAMESPACE_DNS, f"{f.hecho}.{f.col_hecho}")),
         "fromTable": f.hecho, "fromColumn": f.col_hecho, "toTable": f.dim, "toColumn": f.col_dim}
    if (f.hecho, f.col_hecho) in INACTIVAS:
        r["isActive"] = False
    relaciones.append(r)


def parametro(valor):
    return [f'"{valor}" meta [IsParameterQuery = true, Type = "Text", IsParameterQueryRequired = true]']


modelo = {
    "compatibilityLevel": 1567,
    "model": {
        "culture": "es-ES",
        "defaultPowerBIDataSourceVersion": "powerBI_V3",
        "sourceQueryCulture": "es-ES",
        "dataAccessOptions": {"legacyRedirects": True, "returnErrorValuesAsNull": True},
        "tables": tablas,
        "relationships": relaciones,
        "expressions": [
            {"name": "Servidor", "kind": "m", "expression": parametro("localhost"),
             "description": "Instancia de SQL Server donde está DW_Dinamita.",
             "annotations": [{"name": "PBI_ResultType", "value": "Text"}]},
            {"name": "BaseDatos", "kind": "m", "expression": parametro("DW_Dinamita"),
             "description": "Base de datos del data warehouse (solo se leen tablas del esquema gold).",
             "annotations": [{"name": "PBI_ResultType", "value": "Text"}]},
        ],
        "annotations": [{"name": "PBI_QueryOrder",
                         "value": json.dumps(["Servidor", "BaseDatos"] + [t["name"] for t in tablas])},
                        {"name": "__PBI_TimeIntelligenceEnabled", "value": "0"}],
    },
}

# ----------------------------------------------------------------------------------------------------------------
# 4. Informe (PBIR)
# ----------------------------------------------------------------------------------------------------------------
ESQ = "https://developer.microsoft.com/json-schemas/fabric/item/report/definition"
MEDIDA_TABLA = {m["name"]: t for t, ms in MEDIDAS.items() for m in ms}


def lit(v):
    if isinstance(v, bool):
        return {"expr": {"Literal": {"Value": "true" if v else "false"}}}
    if isinstance(v, (int, float)):
        return {"expr": {"Literal": {"Value": f"{v}D"}}}
    return {"expr": {"Literal": {"Value": "'" + str(v).replace("'", "''") + "'"}}}


def med(nombre):
    t = MEDIDA_TABLA[nombre]
    return {"Measure": {"Expression": {"SourceRef": {"Entity": t}}, "Property": nombre}}, f"{t}.{nombre}"


def col(ref):
    t, c = ref.split(".")
    return {"Column": {"Expression": {"SourceRef": {"Entity": t}}, "Property": c}}, f"{t}.{c}"


def campo(x):
    return med(x) if x in MEDIDA_TABLA else col(x)


def filtro_in(ref, valores, nombre):
    t, c = ref.split(".")
    return {"name": nombre, "field": col(ref)[0], "type": "Categorical",
            "filter": {"Version": 2, "From": [{"Name": "x", "Entity": t, "Type": 0}],
                       "Where": [{"Condition": {"In": {
                           "Expressions": [{"Column": {"Expression": {"SourceRef": {"Source": "x"}},
                                                       "Property": c}}],
                           "Values": [[{"Literal": {"Value": "'" + v + "'"}}] for v in valores]}}}]}}


class Pagina:
    def __init__(self, nombre, titulo, subtitulo):
        self.nombre, self.titulo, self.visuales, self.interacciones = nombre, titulo, [], []
        self.texto(20, 4, 960, 44, titulo, 20, True, "#1F3864")
        self.texto(20, 46, 1240, 52, subtitulo, 10, False, "#404040")

    def _agregar(self, x, y, w, h, visual, filtros=None):
        n = f"{self.nombre}_v{len(self.visuales):02d}"
        cont = {"$schema": f"{ESQ}/visualContainer/1.0.0/schema.json", "name": n,
                "position": {"x": x, "y": y, "z": len(self.visuales) * 1000, "height": h, "width": w,
                             "tabOrder": len(self.visuales) * 1000},
                "visual": visual}
        if filtros:
            cont["filterConfig"] = {"filters": filtros}
        self.visuales.append(cont)

    def texto(self, x, y, w, h, texto, tam, negrita, color):
        estilo = {"fontSize": f"{tam}pt", "color": color}
        if negrita:
            estilo["fontWeight"] = "bold"
        self._agregar(x, y, w, h, {"visualType": "textbox", "objects": {"general": [{"properties": {
            "paragraphs": [{"textRuns": [{"value": texto, "textStyle": estilo}]}]}}]}})

    def grafico(self, tipo, x, y, w, h, roles, titulo=None, orden=None, filtros=None, objetos=None):
        estado = {}
        for rol, campos in roles.items():
            proy = []
            for c in campos:
                f, q = campo(c)
                proy.append({"field": f, "queryRef": q})
            estado[rol] = {"projections": proy}
        consulta = {"queryState": estado}
        if orden:
            ref, direccion = orden
            consulta["sortDefinition"] = {"sort": [{"field": campo(ref)[0], "direction": direccion}],
                                          "isDefaultSort": False}
        visual = {"visualType": tipo, "query": consulta, "drillFilterOtherVisuals": True}
        if objetos:
            visual["objects"] = objetos
        if titulo:
            visual["visualContainerObjects"] = {"title": [{"properties": {"show": lit(True), "text": lit(titulo)}}]}
        self._agregar(x, y, w, h, visual, filtros)

    def tarjetas(self, medidas, y=100, h=90, x0=20, ancho_total=1240, decimales=None):
        gap = 10
        w = (ancho_total - gap * (len(medidas) - 1)) // len(medidas)
        for i, mm in enumerate(medidas):
            self.grafico("card", x0 + i * (w + gap), y, w, h, {"Values": [mm]}, objetos={
                "labels": [{"properties": dict({"fontSize": lit(20 if len(medidas) > 5 else 24)},
                                               **({"labelPrecision": lit(decimales[mm])} if decimales and mm in decimales else {}))}],
                "categoryLabels": [{"properties": {"fontSize": lit(10)}}]})

    def segmentador(self, ref, x=1040, y=8, w=220, h=44, unico=False, filtros=None):
        obj = {"data": [{"properties": {"mode": lit("Dropdown")}}]}
        if unico:
            obj["selection"] = [{"properties": {"singleSelect": lit(True)}}]
        self.grafico("slicer", x, y, w, h, {"Values": [ref]}, objetos=obj, filtros=filtros)


paginas = []
D1_FILTRO = [filtro_in("dim_modelo_ml.decision_id", ["D1"], "fD1")]

# --- Resumen
p = Pagina("p0resumen", "Resumen ejecutivo · Global Superstore 2012-2015",
           "Apoya a todas las decisiones (D1-D6): vista general de ventas, rentabilidad, devoluciones y logística. "
           "Use el filtro de año para comparar períodos.")
p.segmentador("dim_fecha.anio")
p.tarjetas(["Ventas", "Ganancia", "Margen %", "Pedidos", "Tasa de pérdida %", "Tasa de devolución %",
            "Cumplimiento SLA %"])
p.grafico("lineChart", 20, 200, 620, 250, {"Category": ["dim_fecha.inicio_mes"], "Y": ["Ventas", "Ganancia"]},
          "Ventas y ganancia mensual")
p.grafico("clusteredColumnChart", 650, 200, 610, 250,
          {"Category": ["dim_fecha.anio"], "Series": ["dim_geografia.market"], "Y": ["Ventas"]},
          "Ventas por año y mercado")
p.grafico("clusteredBarChart", 20, 460, 620, 250, {"Category": ["dim_producto.sub_category"], "Y": ["Ganancia"]},
          "Ganancia por subcategoría", orden=("Ganancia", "Descending"))
p.grafico("tableEx", 650, 460, 610, 250,
          {"Values": ["dim_geografia.market", "Ventas", "Crecimiento vs. año anterior %", "Margen %", "Clientes activos",
                      "Ranking de mercado por ventas"]},
          "Mercados: ventas, crecimiento y margen", orden=("Ventas", "Descending"))
paginas.append(p)

# --- D1
p = Pagina("p1pronostico", "D1 · Pronóstico de ventas mensuales (Prophet vs. ARIMA)",
           "Decisión D1: ¿cuánto inventario comprar y qué meta mensual de ventas fijar? · Decisor: Gerente de "
           "Planificación Comercial · Frecuencia: mensual · KPI: MAPE = promedio(|real − pronóstico| / real) × 100")
p.segmentador("dim_modelo_ml.nombre_modelo", x=1000, w=260, unico=True, filtros=D1_FILTRO)
p.tarjetas(["Modelo elegido", "MAPE del modelo elegido", "Ventas reales 2015", "Pronóstico 2016",
            "Crecimiento esperado 2016 %"], decimales={"Ventas reales 2015": 2, "Pronóstico 2016": 2})
p.grafico("lineChart", 20, 200, 1240, 300,
          {"Category": ["dim_fecha.inicio_mes"],
           "Y": ["Venta real mensual", "Pronóstico", "Límite inferior IC95", "Límite superior IC95"]},
          "Venta real vs. pronóstico (2012-2014 ajuste, 2015 prueba, 2016 futuro) · sin selección = modelo elegido")
p.grafico("clusteredColumnChart", 20, 510, 420, 200,
          {"Category": ["dim_modelo_ml.nombre_modelo"], "Y": ["MAPE prueba %"]},
          "MAPE en 2015 por modelo (menor es mejor)", orden=("MAPE prueba %", "Ascending"), filtros=D1_FILTRO)
p.grafico("pivotTable", 450, 510, 810, 200,
          {"Rows": ["dim_modelo_ml.nombre_modelo"], "Columns": ["fact_evaluacion_modelo.metrica"],
           "Values": ["Valor de la métrica"]},
          "Métricas de prueba (2015) de Prophet, ARIMA y la referencia ingenua",
          filtros=D1_FILTRO + [filtro_in("fact_evaluacion_modelo.conjunto", ["Prueba"], "fPrueba")], objetos={"subTotals": [{"properties": {"rowSubtotals": lit(False), "columnSubtotals": lit(False)}}]})
# El segmentador de modelo solo cambia la línea de pronóstico; la comparación siempre muestra los tres modelos.
seg = p.visuales[2]["name"]
p.interacciones = [{"source": seg, "target": v["name"], "type": "NoFilter"} for v in p.visuales[-2:]]
paginas.append(p)

# --- D2
p = Pagina("p2segmentos", "D2 · Segmentos de clientes (K-Means sobre RFM)",
           "Decisión D2: ¿qué campaña de fidelización aplicar a cada tipo de cliente? · Decisor: Gerente de "
           "Marketing (CRM) · Frecuencia: trimestral · KPI: tasa de recompra = clientes con 2+ pedidos / clientes")
p.tarjetas(["Tasa de recompra %", "Clientes segmentados", "Ventas de los clientes", "Silueta K-Means",
            "Davies-Bouldin K-Means"])
p.grafico("clusteredColumnChart", 20, 200, 620, 250,
          {"Category": ["dim_segmento_rfm.nombre_segmento"], "Y": ["% de clientes", "% de ventas"]},
          "Peso de cada segmento en clientes y ventas", orden=("% de ventas", "Descending"))
p.grafico("scatterChart", 650, 200, 610, 250,
          {"Category": ["dim_segmento_rfm.nombre_segmento"], "Series": ["dim_segmento_rfm.nombre_segmento"],
           "X": ["Recencia media (días)"], "Y": ["Monto medio por cliente"], "Size": ["Clientes segmentados"]},
          "Recencia vs. monto medio (tamaño = clientes)")
p.grafico("tableEx", 20, 460, 1240, 250,
          {"Values": ["dim_segmento_rfm.nombre_segmento", "Clientes segmentados", "Recencia media (días)",
                      "Frecuencia media (pedidos)", "Monto medio por cliente", "Ganancia de los clientes",
                      "dim_segmento_rfm.accion_recomendada"]},
          "Acción recomendada por segmento", orden=("Ganancia de los clientes", "Descending"))
paginas.append(p)

# --- D3
p = Pagina("p3descuentos", "D3 · Descuentos y riesgo de venta a pérdida (árbol de decisión)",
           "Decisión D3: ¿hasta qué descuento aprobar en cada subcategoría? · Decisor: Gerente Comercial · "
           "Frecuencia: semanal · KPI: tasa de pérdida = líneas con ganancia < 0 / líneas de venta")
p.segmentador("dim_fecha.anio")
p.tarjetas(["Tasa de pérdida %", "Pérdida generada", "Descuento medio %", "F1 del árbol (prueba)",
            "AUC del árbol (prueba)"])
p.grafico("clusteredColumnChart", 20, 200, 620, 250,
          {"Category": ["dim_tramo_descuento.tramo"], "Y": ["Tasa de pérdida %"]},
          "Tasa de pérdida por tramo de descuento", orden=("dim_tramo_descuento.tramo", "Ascending"))
p.grafico("clusteredBarChart", 650, 200, 610, 250,
          {"Category": ["dim_producto.sub_category"], "Y": ["Prob. media de pérdida"]},
          "Riesgo medio de pérdida estimado por el árbol (2015)",
          orden=("Prob. media de pérdida", "Descending"))
p.grafico("tableEx", 20, 460, 620, 250,
          {"Values": ["fact_riesgo_perdida.nivel_riesgo", "Líneas evaluadas 2015",
                      "Prob. media de pérdida", "Pérdida real 2015 %"]},
          "Nivel de riesgo del árbol vs. pérdida real (2015)",
          orden=("Prob. media de pérdida", "Descending"))
p.grafico("clusteredBarChart", 650, 460, 610, 250, {"Category": ["dim_geografia.market"], "Y": ["Pérdida generada"]},
          "Pérdida generada por mercado", orden=("Pérdida generada", "Descending"))
paginas.append(p)

# --- D4
p = Pagina("p4devoluciones", "D4 · Devoluciones y postventa por región",
           "Decisión D4: ¿en qué regiones actuar para reducir devoluciones? · Decisor: Gerente de Postventa con los "
           "responsables regionales · Frecuencia: mensual · KPI: tasa de devolución = monto devuelto / ventas")
p.segmentador("dim_fecha.anio")
p.tarjetas(["Monto devuelto", "Tasa de devolución %", "Pedidos devueltos", "Tasa de pedidos devueltos %",
            "Ganancia revertida"])
p.grafico("clusteredBarChart", 20, 200, 620, 250,
          {"Category": ["dim_geografia.region"], "Y": ["Tasa de devolución %"]},
          "Tasa de devolución por región", orden=("Tasa de devolución %", "Descending"))
p.grafico("lineChart", 650, 200, 610, 250, {"Category": ["dim_fecha.inicio_mes"], "Y": ["Monto devuelto"]},
          "Monto devuelto por mes")
p.grafico("tableEx", 20, 460, 1240, 250,
          {"Values": ["dim_geografia.responsable_region", "dim_geografia.market", "dim_geografia.region",
                      "Pedidos devueltos", "Monto devuelto", "Ventas", "Tasa de devolución %",
                      "Ganancia revertida"]},
          "Responsables regionales: devoluciones y tasa", orden=("Tasa de devolución %", "Descending"))
paginas.append(p)

# --- D5
p = Pagina("p5logistica", "D5 · Logística: costo de envío y cumplimiento del SLA",
           "Decisión D5: ¿qué modo de envío y prioridad ajustar para cumplir el SLA al menor costo? · Decisor: Jefe "
           "de Logística · Frecuencia: semanal · KPI: cumplimiento SLA = envíos con días ≤ SLA / envíos")
p.segmentador("dim_fecha.anio")
p.tarjetas(["Cumplimiento SLA %", "Envíos", "Días de envío promedio", "Costo envío / venta %",
            "Costo de envío total"])
p.grafico("clusteredColumnChart", 20, 200, 620, 250,
          {"Category": ["dim_modo_envio.modo_envio_es"], "Y": ["Cumplimiento SLA %"]},
          "Cumplimiento del SLA por modo de envío", orden=("dim_modo_envio.modo_envio_es", "Ascending"))
p.grafico("pivotTable", 650, 200, 610, 250,
          {"Rows": ["dim_modo_envio.modo_envio_es"], "Columns": ["dim_prioridad.prioridad_es"],
           "Values": ["Cumplimiento SLA %"]},
          "Cumplimiento SLA: modo de envío x prioridad")
p.grafico("lineChart", 20, 460, 620, 250, {"Category": ["dim_fecha.inicio_mes"], "Y": ["Cumplimiento SLA %"]},
          "Evolución mensual del cumplimiento del SLA")
p.grafico("clusteredBarChart", 650, 460, 610, 250,
          {"Category": ["dim_geografia.market"], "Y": ["Costo envío / venta %"]},
          "Costo de envío sobre la venta por mercado", orden=("Costo envío / venta %", "Descending"))
paginas.append(p)

# --- D6
p = Pagina("p6paises", "D6 · Perfil de países (PCA)",
           "Decisión D6: ¿en qué países crecer, mantener o corregir la política de precios? · Decisor: Director "
           "Comercial Internacional · Frecuencia: semestral · KPI: margen por país = ganancia / ventas")
p.tarjetas(["Países analizados", "Varianza explicada 3 CP %", "Ventas del país", "Margen del país %"])
p.grafico("scatterChart", 20, 200, 620, 510,
          {"Category": ["dim_pais.country"], "Series": ["fact_pca_paises.perfil_pais"],
           "X": ["Eje escala (PC2)"], "Y": ["Eje rentabilidad (PC1)"], "Size": ["Ventas del país"]},
          "Mapa PCA: escala (X) vs. rentabilidad (Y) · países con 20+ pedidos")
p.grafico("clusteredBarChart", 650, 200, 610, 250,
          {"Category": ["fact_pca_paises.perfil_pais"], "Y": ["Ventas del país"]},
          "Ventas por perfil de país", orden=("Ventas del país", "Descending"))
p.grafico("tableEx", 650, 460, 610, 250,
          {"Values": ["dim_pais.country", "dim_pais.income_level", "fact_pca_paises.perfil_pais",
                      "Ventas del país", "Margen del país %"]},
          "Países por perfil", orden=("Ventas del país", "Descending"))
paginas.append(p)

# --- Modelos
p = Pagina("p7modelos", "Evaluación de los modelos de minería guardados en la capa Oro",
           "Apoya a D1, D2, D3 y D6: métricas de Prophet, ARIMA, la referencia ingenua, K-Means, el árbol de "
           "decisión y el PCA, leídas de gold.fact_evaluacion_modelo y gold.dim_modelo_ml.")
p.grafico("tableEx", 20, 100, 760, 610,
          {"Values": ["dim_modelo_ml.decision_id", "dim_modelo_ml.nombre_modelo", "fact_evaluacion_modelo.conjunto",
                      "fact_evaluacion_modelo.metrica", "Valor de la métrica"]},
          "Métricas por modelo", orden=("dim_modelo_ml.decision_id", "Ascending"), objetos={"total": [{"properties": {"totals": lit(False)}}]})
p.grafico("tableEx", 790, 100, 470, 260,
          {"Values": ["dim_modelo_ml.decision_id", "dim_modelo_ml.nombre_modelo", "dim_modelo_ml.familia",
                      "dim_modelo_ml.notebook", "dim_modelo_ml.es_modelo_elegido"]},
          "Catálogo de modelos (dim_modelo_ml)", orden=("dim_modelo_ml.decision_id", "Ascending"),
          filtros=[filtro_in("dim_modelo_ml.decision_id", ["D1", "D2", "D3", "D6"], "fModelos")], objetos={"total": [{"properties": {"totals": lit(False)}}]})
p.texto(790, 380, 470, 330,
        "Cómo leer las métricas · D1 (pronóstico): MAPE y RMSE en 2015, menor es mejor; se elige el modelo con menor "
        "MAPE (SARIMA 6,41 % frente a Prophet 13,35 % y la referencia 19,44 %). · D2 (K-Means): silueta y "
        "Davies-Bouldin miden qué tan separados están los segmentos; ARI ≈ 1 indica segmentos estables. · D3 (árbol): "
        "F1 y AUC en 2015, datos que el modelo no vio; la referencia es la regla «descuento > 20 %» (F1 0,856). · D6 "
        "(PCA): varianza explicada por los componentes que cumplen el criterio de Kaiser.", 11, False, "#404040")
paginas.append(p)

# ----------------------------------------------------------------------------------------------------------------
# 5. Escritura de archivos
# ----------------------------------------------------------------------------------------------------------------
def escribir(ruta, obj):
    ruta.parent.mkdir(parents=True, exist_ok=True)
    texto = obj if isinstance(obj, str) else json.dumps(obj, ensure_ascii=False, indent=2)
    ruta.write_text(texto, encoding="utf-8")


PESTANAS = {"p0resumen": "Resumen ejecutivo", "p1pronostico": "D1 Pronóstico de ventas",
            "p2segmentos": "D2 Segmentos de clientes", "p3descuentos": "D3 Descuentos y pérdidas",
            "p4devoluciones": "D4 Devoluciones", "p5logistica": "D5 Logística y SLA",
            "p6paises": "D6 Perfil de países (PCA)", "p7modelos": "Evaluación de modelos"}
SM, RP = SALIDA / f"{NOMBRE}.SemanticModel", SALIDA / f"{NOMBRE}.Report"
for d in (SM, RP):
    if d.exists():
        shutil.rmtree(d)

escribir(SALIDA / f"{NOMBRE}.pbip", {
    "$schema": "https://developer.microsoft.com/json-schemas/fabric/pbip/pbipProperties/1.0.0/schema.json",
    "version": "1.0", "artifacts": [{"report": {"path": f"{NOMBRE}.Report"}}],
    "settings": {"enableAutoRecovery": True}})
escribir(SM / "definition.pbism", {"version": "1.0", "settings": {}})
escribir(SM / "model.bim", modelo)
escribir(RP / "definition.pbir", {
    "$schema": "https://developer.microsoft.com/json-schemas/fabric/item/report/definitionProperties/1.0.0/schema.json",
    "version": "4.0", "datasetReference": {"byPath": {"path": f"../{NOMBRE}.SemanticModel"}}})
escribir(RP / "definition" / "version.json", {"$schema": f"{ESQ}/versionMetadata/1.0.0/schema.json",
                                              "version": "2.0.0"})
escribir(RP / "definition" / "report.json", {
    "$schema": f"{ESQ}/report/1.0.0/schema.json",
    "themeCollection": {"baseTheme": {"name": TEMA, "reportVersionAtImport": "5.59", "type": "SharedResources"}},
    "layoutOptimization": "None",
    "resourcePackages": [{"name": "SharedResources", "type": "SharedResources",
                          "items": [{"name": TEMA, "path": f"BaseThemes/{TEMA}.json", "type": "BaseTheme"}]}],
    "settings": {"useStylableVisualContainerHeader": True, "defaultDrillFilterOtherVisuals": True}})
escribir(RP / "definition" / "pages" / "pages.json", {
    "$schema": f"{ESQ}/pagesMetadata/1.0.0/schema.json",
    "pageOrder": [pg.nombre for pg in paginas], "activePageName": paginas[0].nombre})
for pg in paginas:
    base = RP / "definition" / "pages" / pg.nombre
    pagina = {"$schema": f"{ESQ}/page/1.0.0/schema.json", "name": pg.nombre, "displayName": PESTANAS[pg.nombre],
              "displayOption": "FitToPage", "height": 720, "width": 1280}
    if pg.interacciones:
        pagina["visualInteractions"] = pg.interacciones
    escribir(base / "page.json", pagina)
    for v in pg.visuales:
        escribir(base / "visuals" / v["name"] / "visual.json", v)
destino_tema = RP / "StaticResources" / "SharedResources" / "BaseThemes" / f"{TEMA}.json"
destino_tema.parent.mkdir(parents=True, exist_ok=True)
shutil.copyfile(TEMA_ORIGEN / f"{TEMA}.json", destino_tema)

print(f"Tablas: {len(tablas)} | relaciones: {len(relaciones)} | medidas: {sum(len(v) for v in MEDIDAS.values())} | "
      f"páginas: {len(paginas)} | visuales: {sum(len(pg.visuales) for pg in paginas)}")
