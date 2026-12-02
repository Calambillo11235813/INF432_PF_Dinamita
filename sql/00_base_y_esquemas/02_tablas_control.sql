/*
===============================================================================
Script:      02_tablas_control.sql
Propósito:   Crea las tablas de auditoría y control de calidad del ETL
             (cifras de control y filas rechazadas).
===============================================================================
*/
USE DW_Dinamita;
GO

IF OBJECT_ID('etl.dwh_load_log', 'U') IS NOT NULL
    DROP TABLE etl.dwh_load_log;
GO
CREATE TABLE etl.dwh_load_log (
    log_id            INT IDENTITY(1,1) PRIMARY KEY,
    fecha_carga       DATETIME2      NOT NULL DEFAULT GETDATE(),
    capa              NVARCHAR(20)   NOT NULL,
    proceso           NVARCHAR(100)  NOT NULL,
    tabla_destino     NVARCHAR(100)  NOT NULL,
    filas_leidas      INT            NOT NULL,
    filas_rechazadas  INT            NOT NULL DEFAULT 0,
    filas_cargadas    INT            NOT NULL,
    suma_origen       DECIMAL(18,2)  NULL,
    suma_destino      DECIMAL(18,2)  NULL,
    diferencia        AS (suma_origen - suma_destino),
    duracion_seg      INT            NULL,
    estado            NVARCHAR(20)   NOT NULL DEFAULT 'OK'
);
GO

IF OBJECT_ID('etl.dwh_rejected_rows', 'U') IS NOT NULL
    DROP TABLE etl.dwh_rejected_rows;
GO
CREATE TABLE etl.dwh_rejected_rows (
    rejected_id       INT IDENTITY(1,1) PRIMARY KEY,
    fecha_rechazo     DATETIME2      NOT NULL DEFAULT GETDATE(),
    capa              NVARCHAR(20)   NOT NULL,
    tabla_origen      NVARCHAR(100)  NOT NULL,
    clave_registro    NVARCHAR(100)  NULL,
    regla_incumplida  NVARCHAR(200)  NOT NULL,
    detalle_fila      NVARCHAR(MAX)  NULL
);
GO