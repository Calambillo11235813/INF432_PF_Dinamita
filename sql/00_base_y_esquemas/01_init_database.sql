/*
===============================================================================
Script:      01_init_database.sql
Propósito:   Crea la base de datos DW_Dinamita y los esquemas de la 
             arquitectura medallón (bronze, silver, gold) más el esquema etl.
Advertencia: Si la base DW_Dinamita ya existe, será eliminada y recreada.
===============================================================================
*/
USE master;
GO

IF EXISTS (SELECT 1 FROM sys.databases WHERE name = 'DW_Dinamita')
BEGIN
    ALTER DATABASE DW_Dinamita SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE DW_Dinamita;
END;
GO

CREATE DATABASE DW_Dinamita;
GO

USE DW_Dinamita;
GO

CREATE SCHEMA bronze;
GO
CREATE SCHEMA silver;
GO
CREATE SCHEMA gold;
GO
CREATE SCHEMA etl;
GO