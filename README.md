# INF432 — Proyecto Final: Sistema de Soporte a la Decisión (Grupo Dinamita)

**Universidad Autónoma «Gabriel René Moreno» (UAGRM)**  
Facultad de Ingeniería en Ciencias de la Computación y Telecomunicaciones  
**Asignatura:** INF432 — Sistemas para el Soporte a la Toma de Decisiones  
**Base de datos:** `DW_Dinamita` (SQL Server 2022)

---

## Integrantes y Roles

| Integrante | Registro | Rol principal | Entregables a cargo |
| :--- | :---: | :--- | :--- |
| **Diogo Nicolas Rodríguez Gómez** | 221045686 | Líder / Arquitecto DW y Capa Oro | Base `DW_Dinamita`, esquemas, control ETL, 4.ª fuente JSON (Banco Mundial), Capa Oro física (esquema constelación + SCD2), 6 vistas analíticas, 8 consultas OLAP/ventana, `ejecutar_todo.sql` e integración final |
| **Yossy Carmelita Yanma Villarroel** | 217182844 | Ingeniera ETL (Bronce/Plata) y BI | Ingesta cruda (`bronze`), limpieza/tipado/rechazos (`silver`), Bitácora ETL completa e informes interactivos en Power BI conectados exclusivamente a Capa Oro |
| **Claudia Liseth Cortez Siles** | 222008121 | Científica de Datos y Comunicación | 5 notebooks en Python sobre Capa Oro (Prophet, ARIMA + comparación, K-Means RFM, Árbol de Decisión y PCA), escritura de resultados en `gold.ml_*` y Diapositivas |

---

## Rubro, Escenario y Fuentes de Datos

El sistema apoya la toma de decisiones de una empresa de **comercio minorista global (retail multicanal)** que opera en 7 mercados y 165 países durante el período **2012–2015 (48 meses completos)**. Se integran **4 fuentes heterogéneas** (3 archivos `.csv` + 1 archivo `.json` externo):

| Fuente | Archivo (`data/raw/`) | Formato | Filas crudas | Filas en Plata | Rol en el DW |
| :--- | :--- | :---: | :---: | :---: | :--- |
| Pedidos (ERP Ventas) | `orders.csv` | CSV | 51.290 | 51.290 | Transacciones de líneas de pedido (`customer_name` eliminado antes de Bronce por regla de ética/PII) |
| Devoluciones (Postventa) | `returns.csv` | CSV | 1.079 | 1.079 | Registro de pedidos devueltos por región |
| Gerentes Regionales (RR. HH.) | `people.csv` | CSV | 24 | 24 | Responsables comerciales por región |
| Catálogo Económico de Países | `wb_countries.json` | JSON | 296 | 217 (+79 rechazadas) | API v2 del Banco Mundial: código ISO-3, región WB, nivel de ingreso económico y capital (79 agregados regionales rechazados en `etl.dwh_rejected_rows`) |

**Citas de origen (APA 7):**
* Kaggle. (2016). *Global Superstore Dataset* [Conjunto de datos]. https://www.kaggle.com/datasets/shekpaul/global-superstore
* World Bank. (2026). *World Bank Countries API (v2)* [Conjunto de datos en formato JSON]. The World Bank Group. https://api.worldbank.org/v2/country?format=json&per_page=400

---

## Arquitectura del Data Warehouse (`DW_Dinamita`)

Implementación de **Arquitectura Medallón** en 4 esquemas (`bronze`, `silver`, `gold`, `etl`):

* **Capa Bronce (`bronze`):** Ingesta cruda sin transformaciones mediante `bronze.load_bronze` (CSV con `BULK INSERT`) y `bronze.load_bronze_wb` (JSON nativo con `OPENROWSET` + `OPENJSON`).
* **Capa Plata (`silver`):** Limpieza, tipado, deduplicación, estandarización canónica de nombres de países (Banco Mundial ↔ Global Superstore) y registro trazable de filas rechazadas en `etl.dwh_rejected_rows`. Cifras de control en `etl.dwh_load_log` conciliadas con diferencia `0.00`.
* **Capa Oro (`gold` — Esquema Constelación):**
  * **4 Dimensiones conformadas** (con clave sustituta y miembro desconocido `-1`): `dim_fecha` (2012–2017), `dim_cliente` (SCD Tipo 1), `dim_producto` (SCD Tipo 2) y `dim_geografia` (SCD Tipo 1 integrando `gs_orders` + `gs_people` + `wb_countries`).
  * **3 Tablas de Hechos:** `fact_ventas` (51.290 filas; grano: línea de pedido), `fact_devoluciones` (1.079 filas; grano: pedido devuelto) y `fact_envios` (25.739 filas; grano: despacho/pedido).
  * **6 Vistas Analíticas:** `vw_serie_ventas_mensual`, `vw_rfm_clientes`, `vw_pedidos_rentabilidad`, `vw_resumen_devoluciones_region`, `vw_desempeno_logistica_sla` y `vw_perfil_paises_pca`.
  * **Tablas de resultados de Minería (escritas desde Python):** `gold.ml_pronostico_ventas`, `gold.ml_segmentos_clientes`, `gold.ml_riesgo_perdida` y `gold.ml_pca_paises`.

---

## Decisiones de Negocio y Algoritmos Aplicados

| ID | Decisión de negocio | Vista / Tablas en Oro | Técnica / Algoritmo |
| :---: | :--- | :--- | :--- |
| **D1** | Planificación de inventario y metas mensuales de venta | `vw_serie_ventas_mensual` → `ml_pronostico_ventas` | **Prophet + ARIMA** (comparados) + SQL Ventana + Power BI |
| **D2** | Fidelización y retención por perfil de cliente | `vw_rfm_clientes` → `ml_segmentos_clientes` | **K-Means (RFM)** + SQL Ventana + Power BI |
| **D3** | Control de descuentos y prevención de ventas a pérdida | `vw_pedidos_rentabilidad` → `ml_riesgo_perdida` | **Árbol de Decisión** + SQL `ROLLUP` + Power BI |
| **D4** | Reducción de devoluciones y gestión de postventa por región | `fact_devoluciones`, `vw_resumen_devoluciones_region` | SQL OLAP (`ROLLUP`) + Power BI |
| **D5** | Optimización de costos logísticos y cumplimiento de SLA | `fact_envios`, `vw_desempeno_logistica_sla` | SQL OLAP (`CUBE`) + Power BI |
| **D6** | Estrategia comercial integral por país y nivel de ingreso | `vw_perfil_paises_pca` → `ml_pca_paises` | **PCA (Reducción de Dimensionalidad)** + SQL Ventana + Power BI |

---

## Estructura del Repositorio

```text
INF432_PF_Dinamita/
├── README.md
├── .gitignore
├── data/
│   ├── raw/                        # orders.csv, returns.csv, people.csv, wb_countries.json
│   └── processed/
├── sql/
│   ├── 00_base_y_esquemas/         # 01_init_database.sql, 02_tablas_control.sql
│   ├── 01_bronze/                  # 01_tablas_bronze.sql, 02_load_bronze.sql, 03_wb_countries_bronze.sql
│   ├── 02_silver/                  # 01_tablas_silver.sql, 02_load_silver.sql, 03_verificaciones_etl.sql, 04_wb_countries_silver.sql
│   ├── 03_gold/                    # 01_tablas_gold.sql, 02_proc_load_gold.sql, 03_vistas_mineria.sql
│   ├── 04_consultas/               # 01_consultas_negocio.sql (8 consultas OLAP/ventana)
│   └── ejecutar_todo.sql           # Script maestro en Modo SQLCMD
├── mineria/
│   ├── requirements.txt
│   ├── 01_prophet.ipynb
│   ├── 02_arima_y_comparacion.ipynb
│   ├── 03_kmeans_clientes.ipynb
│   ├── 04_arbol_rentabilidad.ipynb
│   └── 05_pca_paises.ipynb
├── powerbi/
│   ├── INF432_PF_Dinamita_Informes.pbix
│   └── INF432_PF_Dinamita_Informes.pdf
└── docs/
    ├── INF432_PF_Dinamita_Informe.docx
    ├── INF432_PF_Dinamita_Informe.pdf
    ├── INF432_PF_Dinamita_Bitacora_ETL.pdf
    ├── INF432_PF_Dinamita_Diapositivas.pptx
    └── INF432_PF_Dinamita_Diapositivas.pdf