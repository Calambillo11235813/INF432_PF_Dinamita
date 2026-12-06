"""
conexion.py - Utilidades compartidas por los notebooks de minería.

- Conecta a la base DW_Dinamita con autenticación integrada de Windows
  (sin contraseñas en el repositorio). El servidor y la base se pueden cambiar
  con las variables de entorno DW_SERVIDOR y DW_BASE.
- Los notebooks LEEN solo de la capa Oro (esquema gold) y ESCRIBEN sus
  resultados de vuelta en la capa Oro.
- Todas las rutas son relativas a la carpeta mineria/.
"""
from __future__ import annotations

import os
import random
import urllib.parse
from pathlib import Path

import numpy as np
import pandas as pd
import pyodbc
import sqlalchemy as sa

SEMILLA = 42
SERVIDOR = os.getenv("DW_SERVIDOR", "localhost")
BASE = os.getenv("DW_BASE", "DW_Dinamita")
CARPETA_FIGURAS = Path("figuras")


def fijar_semillas(semilla: int = SEMILLA) -> None:
    """Fija las semillas para que los resultados sean reproducibles."""
    random.seed(semilla)
    np.random.seed(semilla)


def _driver_odbc() -> str:
    for driver in ("ODBC Driver 18 for SQL Server", "ODBC Driver 17 for SQL Server"):
        if driver in pyodbc.drivers():
            return driver
    raise RuntimeError("Instale 'ODBC Driver 17/18 for SQL Server' para conectarse a SQL Server.")


def obtener_engine() -> sa.Engine:
    cadena = (
        f"DRIVER={{{_driver_odbc()}}};SERVER={SERVIDOR};DATABASE={BASE};"
        "Trusted_Connection=yes;TrustServerCertificate=yes;"
    )
    return sa.create_engine(
        "mssql+pyodbc:///?odbc_connect=" + urllib.parse.quote_plus(cadena),
        fast_executemany=True,
    )


ENGINE = obtener_engine()


def leer_oro(consulta: str, **parametros) -> pd.DataFrame:
    """Ejecuta una consulta de lectura. Solo se permiten objetos del esquema gold."""
    texto = consulta.lower()
    if "bronze." in texto or "silver." in texto:
        raise ValueError("Los notebooks solo pueden leer datos de la capa Oro (esquema gold).")
    with ENGINE.connect() as cn:
        return pd.read_sql(sa.text(consulta), cn, params=parametros)


def ejecutar(sentencia: str, **parametros) -> None:
    with ENGINE.begin() as cn:
        cn.execute(sa.text(sentencia), parametros)


def clave_modelo(codigo: str) -> int:
    """Devuelve la clave sustituta del modelo en gold.dim_modelo_ml."""
    df = leer_oro("SELECT modelo_key FROM gold.dim_modelo_ml WHERE codigo_modelo = :c", c=codigo)
    if df.empty:
        raise ValueError(f"El modelo {codigo} no existe en gold.dim_modelo_ml: ejecute antes sql/ejecutar_todo.sql")
    return int(df.iloc[0, 0])


def reemplazar_resultados(tabla: str, df: pd.DataFrame, modelo_key: int) -> int:
    """Borra los resultados anteriores del modelo e inserta los nuevos en una
    sola transacción (el notebook se puede ejecutar varias veces sin duplicar)."""
    with ENGINE.begin() as cn:
        cn.execute(sa.text(f"DELETE FROM gold.{tabla} WHERE modelo_key = :k"), {"k": modelo_key})
        df.to_sql(tabla, cn, schema="gold", if_exists="append", index=False, chunksize=5000)
    return len(df)


def guardar_metricas(modelo_key: int, metricas: dict[str, float], conjunto: str) -> None:
    """Guarda (reemplaza) las métricas de un modelo para un conjunto de evaluación."""
    with ENGINE.begin() as cn:
        cn.execute(
            sa.text("DELETE FROM gold.fact_evaluacion_modelo WHERE modelo_key = :k AND conjunto = :c"),
            {"k": modelo_key, "c": conjunto},
        )
        filas = [
            {"modelo_key": modelo_key, "metrica": m, "conjunto": conjunto, "valor": float(v)}
            for m, v in metricas.items()
        ]
        pd.DataFrame(filas).to_sql("fact_evaluacion_modelo", cn, schema="gold", if_exists="append", index=False)


def registrar_modelo(codigo: str, parametros: str, elegido: bool | None = None) -> None:
    """Actualiza los hiperparámetros y la fecha de entrenamiento del modelo."""
    sentencia = (
        "UPDATE gold.dim_modelo_ml SET parametros = :p, fecha_entrenamiento = SYSDATETIME()"
        + (", es_modelo_elegido = :e" if elegido is not None else "")
        + " WHERE codigo_modelo = :c"
    )
    valores = {"p": parametros[:1000], "c": codigo}
    if elegido is not None:
        valores["e"] = int(elegido)
    ejecutar(sentencia, **valores)


def clave_fecha(fechas: pd.Series) -> pd.Series:
    """Convierte fechas a la clave AAAAMMDD de gold.dim_fecha."""
    return pd.to_datetime(fechas).dt.strftime("%Y%m%d").astype(int)


def guardar_figura(fig, nombre: str) -> None:
    CARPETA_FIGURAS.mkdir(exist_ok=True)
    fig.savefig(CARPETA_FIGURAS / nombre, dpi=150, bbox_inches="tight")
