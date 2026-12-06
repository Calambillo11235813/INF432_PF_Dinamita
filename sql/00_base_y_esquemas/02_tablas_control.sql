/*
===============================================================================
Script:      02_tablas_control.sql
Propósito:   Crea las tablas del esquema etl (control de las cargas):
             - etl.dwh_ejecucion      : una fila por carga completa (Bronce->Plata->Oro)
             - etl.dwh_load_log       : bitácora ETL con cifras de control por tabla
             - etl.dwh_rejected_rows  : filas inválidas rechazadas en Plata, con su regla
             Cada fila de la bitácora y de los rechazos queda asociada a la
             ejecución en curso mediante SESSION_CONTEXT('ejecucion_id'), que
             fija el procedimiento orquestador etl.cargar_todo.
===============================================================================
*/
USE DW_Dinamita;
GO

IF OBJECT_ID('etl.dwh_rejected_rows', 'U') IS NOT NULL DROP TABLE etl.dwh_rejected_rows;
IF OBJECT_ID('etl.dwh_load_log', 'U')      IS NOT NULL DROP TABLE etl.dwh_load_log;
IF OBJECT_ID('etl.dwh_ejecucion', 'U')     IS NOT NULL DROP TABLE etl.dwh_ejecucion;
GO

CREATE TABLE etl.dwh_ejecucion (
    ejecucion_id   INT IDENTITY(1,1) CONSTRAINT PK_etl_dwh_ejecucion PRIMARY KEY,
    fecha_inicio   DATETIME2     NOT NULL DEFAULT SYSDATETIME(),
    fecha_fin      DATETIME2     NULL,
    duracion_seg   AS DATEDIFF(SECOND, fecha_inicio, fecha_fin),
    estado         NVARCHAR(20)  NOT NULL DEFAULT N'EN CURSO',   -- EN CURSO | OK | ERROR
    mensaje_error  NVARCHAR(4000) NULL
);
GO

CREATE TABLE etl.dwh_load_log (
    log_id            INT IDENTITY(1,1) CONSTRAINT PK_etl_dwh_load_log PRIMARY KEY,
    ejecucion_id      INT            NULL DEFAULT CAST(SESSION_CONTEXT(N'ejecucion_id') AS INT),
    fecha_carga       DATETIME2      NOT NULL DEFAULT SYSDATETIME(),
    capa              NVARCHAR(20)   NOT NULL,   -- Bronce | Plata | Oro
    proceso           NVARCHAR(100)  NOT NULL,
    tabla_destino     NVARCHAR(100)  NOT NULL,
    filas_leidas      INT            NOT NULL,
    filas_rechazadas  INT            NOT NULL DEFAULT 0,
    filas_cargadas    INT            NOT NULL,
    suma_origen       DECIMAL(18,2)  NULL,
    suma_destino      DECIMAL(18,2)  NULL,
    diferencia        AS (suma_origen - suma_destino),
    duracion_seg      INT            NULL,
    estado            NVARCHAR(20)   NOT NULL DEFAULT 'OK',
    CONSTRAINT CK_etl_dwh_load_log_capa CHECK (capa IN (N'Bronce', N'Plata', N'Oro')),
    CONSTRAINT FK_etl_dwh_load_log_ejecucion FOREIGN KEY (ejecucion_id) REFERENCES etl.dwh_ejecucion (ejecucion_id)
);
GO

CREATE TABLE etl.dwh_rejected_rows (
    rejected_id       INT IDENTITY(1,1) CONSTRAINT PK_etl_dwh_rejected_rows PRIMARY KEY,
    ejecucion_id      INT            NULL DEFAULT CAST(SESSION_CONTEXT(N'ejecucion_id') AS INT),
    fecha_rechazo     DATETIME2      NOT NULL DEFAULT SYSDATETIME(),
    capa              NVARCHAR(20)   NOT NULL,
    tabla_origen      NVARCHAR(100)  NOT NULL,
    clave_registro    NVARCHAR(100)  NULL,
    regla_incumplida  NVARCHAR(200)  NOT NULL,
    detalle_fila      NVARCHAR(MAX)  NULL,
    CONSTRAINT FK_etl_dwh_rejected_ejecucion FOREIGN KEY (ejecucion_id) REFERENCES etl.dwh_ejecucion (ejecucion_id)
);
GO
