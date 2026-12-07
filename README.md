# INF432 — Proyecto Final: Sistema de Soporte a la Decisión (Grupo 05 · Dinamita)

**Universidad Autónoma «Gabriel René Moreno» (UAGRM)**  
Facultad de Ingeniería en Ciencias de la Computación y Telecomunicaciones  
**Asignatura:** INF432 — Sistemas para el Soporte a la Toma de Decisiones  
**Docente:** Abuawad Lorite Oscar Javier · **Gestión:** II/2026 · **Fecha de entrega:** 07/12/2026  
**Base de datos:** `DW_Dinamita` (SQL Server 2019 o superior; probado en SQL Server 2025)

> Del dato operacional a la decisión: data warehouse en SQL Server con capas Bronce, Plata y Oro, pronóstico con
> Prophet y ARIMA, tres algoritmos más (K-Means, árbol de decisión y PCA) e informes de Power BI conectados solo a la
> capa Oro.

---

## Integrantes y roles

| Integrante | Registro | Rol principal | Entregables a cargo |
| :--- | :---: | :--- | :--- |
| **Diogo Nicolas Rodríguez Gómez** | 221045686 | Líder / Arquitecto DW y Capa Oro | Base `DW_Dinamita`, esquemas, control ETL, 4.ª fuente JSON (Banco Mundial), Capa Oro (esquema constelación, SCD1/SCD2), vistas para minería, consultas OLAP/ventana, `ejecutar_todo.sql` e integración final |
| **Yossy Carmelita Yanma Villarroel** | 217182844 | Ingeniera ETL (Bronce/Plata) y BI | Ingesta cruda (`bronze`), limpieza, tipado y rechazos (`silver`), Bitácora ETL e informes de Power BI conectados exclusivamente a la Capa Oro |
| **Claudia Liseth Cortez Siles** | 222008121 | Científica de Datos y Comunicación | 5 notebooks en Python sobre la Capa Oro (Prophet, ARIMA y comparación, K-Means RFM, árbol de decisión y PCA), escritura de resultados en `gold` y diapositivas |

---

## Rubro, escenario y fuentes de datos

Escenario construido sobre datos públicos: una empresa de **comercio minorista global** (muebles, material de oficina
y tecnología) que vende en **5 mercados** (Africa, Asia Pacific, Europe, LATAM y USCA), **165 países** y **23 regiones**
durante **2012–2015 (48 meses completos)**. Se integran **4 fuentes heterogéneas** (3 CSV + 1 JSON):

| Fuente | Archivo (`data/raw/`) | Formato | Filas crudas | Filas en Plata | Rol en el DW |
| :--- | :--- | :---: | :---: | :---: | :--- |
| Pedidos (ventas) | `orders.csv` | CSV | 51.290 | 51.290 | Líneas de pedido (sin nombre de cliente: se eliminó antes de Bronce por ética / PII) |
| Devoluciones (postventa) | `returns.csv` | CSV | 1.079 | 1.079 | Pedidos devueltos por región |
| Responsables regionales | `people.csv` | CSV | 24 | 24 | Responsable comercial de cada región (seudonimizado: `Responsable_NN`) |
| Catálogo de países | `wb_countries.json` | JSON | 296 | 217 (+79 rechazadas) | API v2 del Banco Mundial: ISO-3, región, nivel de ingreso, capital y coordenadas. Los 79 agregados regionales (p. ej. "World", "Euro area") se rechazan con regla documentada |

La dimensión **`dim_geografia`** se conforma a partir de tres fuentes (`orders` + `people` + `wb_countries`) y
**`dim_pais`** a partir de dos (`orders` + `wb_countries`), con estandarización de nombres de países en Plata.

**Citas de origen (APA 7):**
* Shekpaul. (2016). *Global Superstore dataset* [Conjunto de datos]. Kaggle. https://www.kaggle.com/datasets/shekpaul/global-superstore
* World Bank. (2026). *World Bank countries API (v2)* [Conjunto de datos JSON]. https://api.worldbank.org/v2/country?format=json&per_page=400

---

## Matriz de decisiones (R1)

| ID | Decisión | Decisor | Frecuencia | KPI (fórmula) | Pregunta analítica | Datos de la capa Oro | Técnica | Página Power BI |
| :---: | :--- | :--- | :---: | :--- | :--- | :--- | :--- | :--- |
| **D1** | Cuánto inventario comprar y qué meta mensual de ventas fijar | Gerente de Planificación Comercial | Mensual | **MAPE** = promedio(\|real − pronóstico\| / real) × 100 | ¿Cuánto venderemos cada mes de 2016 y con qué margen de error? | `fact_ventas_mensual`, `vw_serie_ventas_mensual` → `fact_pronostico_ventas`, `fact_evaluacion_modelo` | **Prophet** y **ARIMA** (comparados con una referencia ingenua) + Q1, Q2, Q9, Q11 | D1 Pronóstico de ventas |
| **D2** | Qué campaña de fidelización aplicar a cada tipo de cliente | Gerente de Marketing (CRM) | Trimestral | **Tasa de recompra** = clientes con 2+ pedidos / clientes × 100 | ¿Qué grupos de clientes existen según recencia, frecuencia y monto? | `vw_rfm_clientes` → `fact_segmentos_clientes`, `dim_segmento_rfm` | **K-Means** sobre RFM + Q3, Q10 | D2 Segmentos de clientes |
| **D3** | Hasta qué descuento aprobar en cada subcategoría | Gerente Comercial | Semanal | **Tasa de pérdida** = líneas con ganancia < 0 / líneas de venta × 100 | ¿Qué líneas de venta terminarán con pérdida y por qué? | `vw_pedidos_rentabilidad`, `dim_tramo_descuento` → `fact_riesgo_perdida` | **Árbol de decisión** + Q4, Q5 | D3 Descuentos y pérdidas |
| **D4** | En qué regiones actuar para reducir devoluciones | Gerente de Postventa con los responsables regionales | Mensual | **Tasa de devolución** = monto devuelto / ventas × 100 | ¿Qué regiones y responsables concentran las devoluciones? | `fact_devoluciones`, `dim_responsable`, `vw_resumen_devoluciones_region` | SQL OLAP (ROLLUP) + Q6 | D4 Devoluciones |
| **D5** | Qué modo de envío y prioridad ajustar para cumplir el SLA al menor costo | Jefe de Logística | Semanal | **Cumplimiento SLA** = envíos con días de envío ≤ SLA del modo / envíos × 100 | ¿Dónde se incumple el SLA y cuánto cuesta el envío sobre la venta? | `fact_envios`, `dim_modo_envio`, `dim_prioridad`, `vw_desempeno_logistica_sla` | SQL OLAP (CUBE) + Q7 | D5 Logística y SLA |
| **D6** | En qué países crecer, mantener o corregir la política de precios | Director Comercial Internacional | Semestral | **Margen por país** = ganancia / ventas × 100 | ¿Qué perfiles de país existen al combinar escala, rentabilidad, descuento y logística? | `vw_perfil_paises_pca`, `dim_pais` → `fact_pca_paises` | **PCA** + Q8 | D6 Perfil de países (PCA) |

Los cuatro algoritmos (Prophet, ARIMA, K-Means y árbol de decisión) y el quinto (PCA) apuntan a una fila de la
matriz; cada página del informe indica en su encabezado la decisión, el decisor, la frecuencia y el KPI.

---

## Arquitectura del data warehouse (`DW_Dinamita`)

| Esquema | Contenido | Procedimiento de carga |
| :--- | :--- | :--- |
| `bronze` | Copia fiel de las 4 fuentes (todo como texto) | `bronze.load_bronze` (CSV con `BULK INSERT`) y `bronze.load_bronze_wb` (JSON con `BULK INSERT` + `OPENJSON`) |
| `silver` | Tipado, estandarización, deduplicación (`ROW_NUMBER`, se conserva la primera ocurrencia) y rechazos en `etl.dwh_rejected_rows` | `silver.load_silver` y `silver.load_silver_wb` |
| `gold` | Esquema constelación: 14 dimensiones, 9 hechos, 6 vistas para minería y diccionario de datos | `gold.load_gold` (una transacción, re-ejecutable, SCD1/SCD2) |
| `etl` | Control: `dwh_ejecucion`, `dwh_load_log` (cifras de control por tabla), `dwh_rejected_rows` | `etl.cargar_todo` orquesta las 5 cargas y `etl.registrar_log` marca **ALERTA** si leídas ≠ cargadas + rechazadas |

Cada ejecución completa recibe un `ejecucion_id`; todas las cifras de control y rechazos quedan asociados a ella.
Dos cargas completas seguidas producen exactamente las mismas cifras (no se duplican datos).

### Capa Oro — matriz de bus

| Hecho (grano) | Fecha | Cliente | Producto | Geografía | País | Mercado | Categoría | Segmento | Modo envío | Prioridad | Tramo dto. | Responsable | Modelo ML | Segmento RFM |
| :--- | :-: | :-: | :-: | :-: | :-: | :-: | :-: | :-: | :-: | :-: | :-: | :-: | :-: | :-: |
| `fact_ventas` (línea de pedido) | ✔ pedido / envío | ✔ | ✔ | ✔ | | | | | ✔ | ✔ | ✔ | | | |
| `fact_devoluciones` (pedido devuelto × región) | ✔ | ✔ | | ✔ | | | | | | | | ✔ | | |
| `fact_envios` (pedido × región) | ✔ pedido / envío | ✔ | | ✔ | | | | | ✔ | ✔ | | | | |
| `fact_ventas_mensual` (mes × mercado × subcategoría × segmento) | ✔ mes | | | | | ✔ | ✔ | ✔ | | | | | | |
| `fact_pronostico_ventas` (mes × modelo) | ✔ mes | | | | | | | | | | | | ✔ | |
| `fact_evaluacion_modelo` (modelo × métrica × conjunto) | | | | | | | | | | | | | ✔ | |
| `fact_segmentos_clientes` (cliente × modelo) | | ✔ | | | | | | | | | | | ✔ | ✔ |
| `fact_riesgo_perdida` (línea de pedido × modelo) | ✔ | | ✔ | ✔ | | | | | | | ✔ | | ✔ | |
| `fact_pca_paises` (país × modelo) | | | | | ✔ | | | | | | | | ✔ | |

* **Dimensiones:** `dim_fecha` (generada 2012–2017), `dim_cliente` (SCD1), `dim_producto` (**SCD2**), `dim_geografia`,
  `dim_pais`, `dim_mercado`, `dim_categoria`, `dim_segmento`, `dim_modo_envio` (con SLA objetivo), `dim_prioridad`,
  `dim_tramo_descuento`, `dim_responsable`, `dim_modelo_ml` y `dim_segmento_rfm`. Todas tienen clave sustituta y
  **miembro desconocido `-1`**; todos los hechos tienen claves foráneas e índices.
* **Diccionario de datos:** propiedades extendidas `MS_Description` en las 23 tablas y sus columnas, consultable con
  `SELECT * FROM gold.vw_diccionario_datos`.
* **Vistas para minería:** `vw_serie_ventas_mensual`, `vw_rfm_clientes`, `vw_pedidos_rentabilidad`,
  `vw_resumen_devoluciones_region`, `vw_desempeno_logistica_sla` y `vw_perfil_paises_pca`.

### Consultas analíticas (`sql/04_consultas/01_consultas_negocio.sql`)

11 consultas sobre la Capa Oro con funciones de ventana (`LAG`, `RANK`, `DENSE_RANK`, `ROW_NUMBER`, `SUM/MAX OVER`) y
operaciones OLAP (`ROLLUP`, `CUBE`, `GROUPING SETS`); Q9–Q11 consultan también los resultados de minería guardados
en Oro.

---

## Minería de datos (`mineria/`)

Todos los notebooks leen **solo de la capa Oro** (`conexion.leer_oro` rechaza consultas a `bronze`/`silver`), usan
semilla fija (`SEMILLA = 42`) y rutas relativas, y guardan sus resultados de vuelta en `gold`.

| Notebook | Decisión | Algoritmo | Evaluación | Resultado principal | Guarda en |
| :--- | :---: | :--- | :--- | :--- | :--- |
| `01_prophet.ipynb` | D1 | Prophet (Meta) + descomposición multiplicativa | Entrenamiento 2012–2014, prueba 2015; validación cruzada temporal | MAPE 13,35 % | `fact_pronostico_ventas`, `fact_evaluacion_modelo` |
| `02_arima_y_comparacion.ipynb` | D1 | SARIMA(0,0,1)(1,1,0)₁₂ sobre log(ventas) + referencia ingenua estacional | Misma serie y mismo período de prueba; diagnóstico de residuos | **MAPE 6,41 %** (modelo elegido) vs. Prophet 13,35 % y referencia 19,44 % | `fact_pronostico_ventas`, `fact_evaluacion_modelo` |
| `03_kmeans_clientes.ipynb` | D2 | K-Means sobre RFM estandarizado | Silueta 0,351, Davies-Bouldin 0,889, estabilidad ARI 0,997 | 4 segmentos; "Leales de alto valor" = 28 % de clientes y 54 % de las ventas | `dim_segmento_rfm`, `fact_segmentos_clientes` |
| `04_arbol_rentabilidad.ipynb` | D3 | Árbol de decisión (GridSearchCV con TimeSeriesSplit) | Prueba 2015: F1 0,900, AUC 0,985 (regla "descuento > 20 %": F1 0,856) | Política de descuento máximo por subcategoría | `fact_riesgo_perdida` |
| `05_pca_paises.ipynb` | D6 | PCA sobre 10 indicadores por país | Criterio de Kaiser: 3 componentes, 69,9 % de la varianza | Ejes: rentabilidad vs. descuento, escala y logística; 5 perfiles de país | `fact_pca_paises` |

---

## Informes de Power BI (`powerbi/`)

Proyecto **PBIP** (`INF432_PF_Dinamita_Informes.pbip`) con el modelo semántico en `model.bim` y el informe en formato
PBIR. Se conecta **solo a las 23 tablas del esquema `gold`** (parámetros `Servidor` y `BaseDatos`), replica las 35
relaciones del esquema constelación (la fecha de envío queda como relación inactiva) y define **64 medidas DAX
propias** organizadas por decisión. Tiene **8 páginas**: Resumen ejecutivo, D1 a D6 y Evaluación de modelos; cada
una indica en su encabezado la decisión que apoya.

El proyecto se genera con `python powerbi/generar_pbip.py` a partir del diccionario de datos de la capa Oro
(tablas, columnas, descripciones y relaciones leídas de la base), por lo que se puede regenerar tras cambiar el modelo.

**Abrir y actualizar:**
1. Abrir `powerbi/INF432_PF_Dinamita_Informes.pbip` con Power BI Desktop.
2. Si la base no está en `localhost`: *Transformar datos → Editar parámetros* → `Servidor` / `BaseDatos`.
3. Pulsar **Actualizar ahora** en las barras amarillas (primero relaciones, luego datos). La primera vez pide
   credenciales: *Windows → Usar mis credenciales actuales → Conectar*; si avisa de cifrado (certificado autofirmado
   del servidor local), *Aceptar*.
4. *Archivo → Guardar como* → `INF432_PF_Dinamita_Informes.pbix`, y *Archivo → Exportar → Exportar a PDF* →
   `INF432_PF_Dinamita_Informes.pdf`.

---

## Cómo reconstruir todo (R9)

**Requisitos:** SQL Server 2019+ con autenticación de Windows, `sqlcmd` (ODBC Driver 17 o 18), Python 3.12 y Power BI
Desktop.

**1. Capas Bronce, Plata y Oro (base vacía → carga completa)**

```powershell
# Desde la raíz del repositorio (detecta la ruta sola y ejecuta sql/ejecutar_todo.sql en modo SQLCMD)
powershell -ExecutionPolicy Bypass -File sql\ejecutar_todo.ps1               # servidor localhost
powershell -ExecutionPolicy Bypass -File sql\ejecutar_todo.ps1 -Servidor .\SQLEXPRESS
```

Alternativa en SSMS: abrir `sql/ejecutar_todo.sql`, activar *Consulta → Modo SQLCMD*, cambiar la línea
`:setvar repo_root` por la ruta local del repositorio y ejecutar (F5). El script borra y crea `DW_Dinamita`, crea las
tablas y procedimientos en orden y ejecuta `EXEC etl.cargar_todo`. Al final muestra las cifras de control y el
mensaje **CONCILIACION OK**. Para una segunda carga basta `EXEC etl.cargar_todo @ruta_raw = N'<repo>\data\raw';`.

**2. Minería (en orden, después del paso 1)**

```powershell
python -m venv .venv
.venv\Scripts\pip install -r mineria\requirements.txt
cd mineria
..\.venv\Scripts\jupyter nbconvert --to notebook --execute --inplace 01_prophet.ipynb 02_arima_y_comparacion.ipynb 03_kmeans_clientes.ipynb 04_arbol_rentabilidad.ipynb 05_pca_paises.ipynb --ExecutePreprocessor.timeout=1800
```

Variables de entorno opcionales: `DW_SERVIDOR` (por defecto `localhost`) y `DW_BASE` (por defecto `DW_Dinamita`).

**3. Consultas:** `sqlcmd -S localhost -E -C -d DW_Dinamita -f 65001 -i sql\04_consultas\01_consultas_negocio.sql`

**4. Power BI:** ver la sección anterior.

---

## Hallazgos de calidad de datos (detalle en la Bitácora ETL)

* `people.csv` define las regiones *Eastern Canada* y *Western Canada*, pero los pedidos usan la región *Canada*:
  esas ventas quedan con responsable "Sin asignar".
* 6 devoluciones no tienen una venta con la misma combinación pedido–región; se cargan con geografía `-1`.
* 5 países sin datos del Banco Mundial (French Guiana, Guadeloupe, Martinique, Taiwan, Western Sahara) quedan como
  "No clasificado".
* 79 filas del JSON del Banco Mundial son agregados regionales y se rechazan en Plata.
* 15 pedidos tienen más de una geografía o modo de envío dentro del mismo pedido y región.

---

## Estructura del repositorio

```text
INF432_PF_Dinamita/
├── README.md
├── .gitignore
├── data/
│   ├── raw/                        # orders.csv, returns.csv, people.csv, wb_countries.json
│   └── processed/
├── sql/
│   ├── 00_base_y_esquemas/         # 01_init_database, 02_tablas_control, 03_procs_control
│   ├── 01_bronze/                  # 01_tablas_bronze, 02_load_bronze, 03_wb_countries_bronze
│   ├── 02_silver/                  # 01_tablas_silver, 02_load_silver, 03_verificaciones_etl, 04_wb_countries_silver
│   ├── 03_gold/                    # 01_tablas_gold, 02_proc_load_gold, 03_vistas_mineria, 04_diccionario_datos, 05_prueba_scd2
│   ├── 04_consultas/               # 01_consultas_negocio (11 consultas OLAP / ventana)
│   ├── ejecutar_todo.sql           # carga completa Bronce → Plata → Oro (modo SQLCMD)
│   └── ejecutar_todo.ps1           # lanzador de ejecutar_todo.sql con sqlcmd
├── mineria/
│   ├── requirements.txt
│   ├── conexion.py                 # conexión a la capa Oro y escritura de resultados
│   ├── 01_prophet.ipynb
│   ├── 02_arima_y_comparacion.ipynb
│   ├── 03_kmeans_clientes.ipynb
│   ├── 04_arbol_rentabilidad.ipynb
│   ├── 05_pca_paises.ipynb
│   └── figuras/
├── powerbi/
│   ├── generar_pbip.py             # regenera el proyecto PBIP desde el diccionario de Oro
│   ├── INF432_PF_Dinamita_Informes.pbip (+ .SemanticModel/ y .Report/)
│   ├── INF432_PF_Dinamita_Informes.pbix
│   └── INF432_PF_Dinamita_Informes.pdf
└── docs/
    ├── INF432_PF_Dinamita_Informe.docx / .pdf
    ├── INF432_PF_Dinamita_Bitacora_ETL.pdf (+ .docx editable)
    └── INF432_PF_Dinamita_Diapositivas.pptx / .pdf
```
