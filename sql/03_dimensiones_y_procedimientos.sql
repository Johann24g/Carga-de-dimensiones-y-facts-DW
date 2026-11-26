
USE OpinionesDW;
GO


IF OBJECT_ID('dw.DimFuente') IS NULL
CREATE TABLE dw.DimFuente (
    FuenteKey      INT IDENTITY(1,1) CONSTRAINT PK_DimFuente PRIMARY KEY,
    Codigo         NVARCHAR(10)  NOT NULL CONSTRAINT UQ_DimFuente_Codigo UNIQUE, 
    Nombre         NVARCHAR(60)  NOT NULL,
    TipoFuente     NVARCHAR(30)  NOT NULL,
    FechaCarga     DATETIME2     NOT NULL CONSTRAINT DF_DimFuente_Carga DEFAULT SYSUTCDATETIME(),
    FechaActualiz  DATETIME2     NULL
);
GO

IF OBJECT_ID('dw.DimFecha') IS NULL
CREATE TABLE dw.DimFecha (
    FechaKey       INT          NOT NULL CONSTRAINT PK_DimFecha PRIMARY KEY,       
    Fecha          DATE         NULL,
    Anio           SMALLINT     NOT NULL,
    Trimestre      TINYINT      NOT NULL,
    Mes            TINYINT      NOT NULL,
    NombreMes      NVARCHAR(15) NOT NULL,
    Dia            TINYINT      NOT NULL,
    DiaSemana      TINYINT      NOT NULL,      
    NombreDia      NVARCHAR(15) NOT NULL,
    SemanaAnio     TINYINT      NOT NULL,
    EsFinDeSemana  BIT          NOT NULL
);
GO

IF OBJECT_ID('dw.DimCalificacion') IS NULL
CREATE TABLE dw.DimCalificacion (
    CalificacionKey INT IDENTITY(1,1) CONSTRAINT PK_DimCalificacion PRIMARY KEY,
    Rating          INT           NULL CONSTRAINT UQ_DimCalificacion_Rating UNIQUE, 
    Descripcion     NVARCHAR(40)  NOT NULL,
    Sentimiento     NVARCHAR(15)  NOT NULL,   
    CONSTRAINT CK_DimCalificacion_Rating CHECK (Rating IS NULL OR Rating BETWEEN 1 AND 5)
);
GO

IF OBJECT_ID('dw.DimLote') IS NULL
CREATE TABLE dw.DimLote (
    LoteKey        INT IDENTITY(1,1) CONSTRAINT PK_DimLote PRIMARY KEY,
    BatchId        UNIQUEIDENTIFIER NOT NULL CONSTRAINT UQ_DimLote_Batch UNIQUE,   
    FechaExtraccion DATETIME2       NOT NULL,   
    TotalRegistros INT              NOT NULL,
    FechaCarga     DATETIME2        NOT NULL CONSTRAINT DF_DimLote_Carga DEFAULT SYSUTCDATETIME(),
    FechaActualiz  DATETIME2        NULL
);
GO


IF OBJECT_ID('dw.EtlDimensionLog') IS NULL
CREATE TABLE dw.EtlDimensionLog (
    LogId          BIGINT IDENTITY(1,1) CONSTRAINT PK_EtlDimensionLog PRIMARY KEY,
    Procedimiento  SYSNAME      NOT NULL,
    Dimension      SYSNAME      NOT NULL,
    Insertados     INT          NOT NULL,
    Actualizados   INT          NOT NULL,
    TotalFilas     INT          NOT NULL,
    DuracionMs     INT          NOT NULL,
    Estado         NVARCHAR(10) NOT NULL,      
    Mensaje        NVARCHAR(2000) NULL,
    FechaEjecucion DATETIME2    NOT NULL CONSTRAINT DF_EtlDimLog_Fecha DEFAULT SYSUTCDATETIME()
);
GO




CREATE OR ALTER PROCEDURE dw.usp_Load_DimFuente
    @Insertados   INT OUTPUT,
    @Actualizados INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @t0 DATETIME2 = SYSUTCDATETIME();
    SET @Insertados = 0; SET @Actualizados = 0;

    BEGIN TRY
        BEGIN TRAN;

        DECLARE @acciones TABLE (Accion NVARCHAR(10));

        ;WITH origen AS (
            SELECT DISTINCT
                   UPPER(LTRIM(RTRIM(Source))) AS Codigo
            FROM staging.Opinion
            WHERE Source IS NOT NULL AND LTRIM(RTRIM(Source)) <> ''
        ),
        enriquecido AS (
            SELECT Codigo,
                   CASE Codigo WHEN 'CSV' THEN N'Encuestas internas (CSV)'
                               WHEN 'DB'  THEN N'Reseñas en base de datos'
                               WHEN 'API' THEN N'Comentarios de API REST'
                               ELSE N'Fuente ' + Codigo END AS Nombre,
                   CASE Codigo WHEN 'CSV' THEN N'Archivo plano'
                               WHEN 'DB'  THEN N'Base de datos relacional'
                               WHEN 'API' THEN N'Servicio web'
                               ELSE N'Otro' END AS TipoFuente
            FROM origen
        )
        MERGE dw.DimFuente AS d
        USING enriquecido AS s ON d.Codigo = s.Codigo
        WHEN MATCHED AND (d.Nombre <> s.Nombre OR d.TipoFuente <> s.TipoFuente) THEN
            UPDATE SET d.Nombre = s.Nombre, d.TipoFuente = s.TipoFuente,
                       d.FechaActualiz = SYSUTCDATETIME()
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (Codigo, Nombre, TipoFuente) VALUES (s.Codigo, s.Nombre, s.TipoFuente)
        OUTPUT $action INTO @acciones;

        SELECT @Insertados   = COUNT(CASE WHEN Accion = 'INSERT' THEN 1 END),
               @Actualizados = COUNT(CASE WHEN Accion = 'UPDATE' THEN 1 END)
        FROM @acciones;

        INSERT dw.EtlDimensionLog (Procedimiento, Dimension, Insertados, Actualizados, TotalFilas, DuracionMs, Estado)
        SELECT N'dw.usp_Load_DimFuente', N'dw.DimFuente', @Insertados, @Actualizados,
               (SELECT COUNT(*) FROM dw.DimFuente),
               DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME()), N'OK';

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        INSERT dw.EtlDimensionLog (Procedimiento, Dimension, Insertados, Actualizados, TotalFilas, DuracionMs, Estado, Mensaje)
        VALUES (N'dw.usp_Load_DimFuente', N'dw.DimFuente', 0, 0, 0,
                DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME()), N'ERROR', LEFT(ERROR_MESSAGE(), 2000));
        THROW;
    END CATCH
END;
GO


CREATE OR ALTER PROCEDURE dw.usp_Load_DimCalificacion
    @Insertados   INT OUTPUT,
    @Actualizados INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @t0 DATETIME2 = SYSUTCDATETIME();
    SET @Insertados = 0; SET @Actualizados = 0;

    BEGIN TRY
        BEGIN TRAN;

        DECLARE @acciones TABLE (Accion NVARCHAR(10));

        MERGE dw.DimCalificacion AS d
        USING (VALUES
            (1,    N'Muy mala',      N'Negativo'),
            (2,    N'Mala',          N'Negativo'),
            (3,    N'Regular',       N'Neutral'),
            (4,    N'Buena',         N'Positivo'),
            (5,    N'Excelente',     N'Positivo'),
            (NULL, N'Sin calificar', N'Sin calificar')
        ) AS s (Rating, Descripcion, Sentimiento)
          ON (d.Rating = s.Rating) OR (d.Rating IS NULL AND s.Rating IS NULL)
        WHEN MATCHED AND (d.Descripcion <> s.Descripcion OR d.Sentimiento <> s.Sentimiento) THEN
            UPDATE SET d.Descripcion = s.Descripcion, d.Sentimiento = s.Sentimiento
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (Rating, Descripcion, Sentimiento) VALUES (s.Rating, s.Descripcion, s.Sentimiento)
        OUTPUT $action INTO @acciones;

        SELECT @Insertados   = COUNT(CASE WHEN Accion = 'INSERT' THEN 1 END),
               @Actualizados = COUNT(CASE WHEN Accion = 'UPDATE' THEN 1 END)
        FROM @acciones;

        INSERT dw.EtlDimensionLog (Procedimiento, Dimension, Insertados, Actualizados, TotalFilas, DuracionMs, Estado)
        SELECT N'dw.usp_Load_DimCalificacion', N'dw.DimCalificacion', @Insertados, @Actualizados,
               (SELECT COUNT(*) FROM dw.DimCalificacion),
               DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME()), N'OK';

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        INSERT dw.EtlDimensionLog (Procedimiento, Dimension, Insertados, Actualizados, TotalFilas, DuracionMs, Estado, Mensaje)
        VALUES (N'dw.usp_Load_DimCalificacion', N'dw.DimCalificacion', 0, 0, 0,
                DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME()), N'ERROR', LEFT(ERROR_MESSAGE(), 2000));
        THROW;
    END CATCH
END;
GO


CREATE OR ALTER PROCEDURE dw.usp_Load_DimFecha
    @Insertados   INT OUTPUT,
    @Actualizados INT OUTPUT,
    @FechaInicio  DATE = NULL,
    @FechaFin     DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET DATEFIRST 1;                                  
    DECLARE @t0 DATETIME2 = SYSUTCDATETIME();
    SET @Insertados = 0; SET @Actualizados = 0;

    BEGIN TRY
        IF @FechaInicio IS NULL
            SELECT @FechaInicio = MIN(CAST(f AS DATE))
            FROM (SELECT OpinionDate AS f FROM staging.Opinion
                  UNION ALL SELECT ExtractedAt FROM staging.Opinion) x
            WHERE f IS NOT NULL;

        IF @FechaFin IS NULL
            SELECT @FechaFin = DATEFROMPARTS(YEAR(MAX(CAST(f AS DATE))), 12, 31)
            FROM (SELECT OpinionDate AS f FROM staging.Opinion
                  UNION ALL SELECT ExtractedAt FROM staging.Opinion) x
            WHERE f IS NOT NULL;

        
        IF @FechaInicio IS NULL OR @FechaFin IS NULL
        BEGIN
            SET @FechaInicio = CAST(SYSUTCDATETIME() AS DATE);
            SET @FechaFin    = @FechaInicio;
        END

        IF @FechaFin < @FechaInicio
            THROW 50001, 'dw.usp_Load_DimFecha: @FechaFin no puede ser menor que @FechaInicio.', 1;
        IF DATEDIFF(DAY, @FechaInicio, @FechaFin) > 36600
            THROW 50002, 'dw.usp_Load_DimFecha: el rango solicitado supera 100 años.', 1;

        BEGIN TRAN;

        DECLARE @acciones TABLE (Accion NVARCHAR(10));
        DECLARE @dias INT = DATEDIFF(DAY, @FechaInicio, @FechaFin);

        ;WITH n AS (                                  
            SELECT TOP (@dias + 1) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS i
            FROM sys.all_objects a CROSS JOIN sys.all_objects b
        ),
        calendario AS (
            SELECT DATEADD(DAY, i, @FechaInicio) AS Fecha FROM n
        ),
        origen AS (
            SELECT CAST(CONVERT(CHAR(8), Fecha, 112) AS INT)            AS FechaKey,
                   Fecha,
                   CAST(YEAR(Fecha) AS SMALLINT)                        AS Anio,
                   CAST(DATEPART(QUARTER, Fecha) AS TINYINT)            AS Trimestre,
                   CAST(MONTH(Fecha) AS TINYINT)                        AS Mes,
                   CAST(CHOOSE(MONTH(Fecha), N'Enero', N'Febrero', N'Marzo', N'Abril', N'Mayo', N'Junio',
                        N'Julio', N'Agosto', N'Septiembre', N'Octubre', N'Noviembre', N'Diciembre') AS NVARCHAR(15)) AS NombreMes,
                   CAST(DAY(Fecha) AS TINYINT)                          AS Dia,
                   CAST(DATEPART(WEEKDAY, Fecha) AS TINYINT)            AS DiaSemana,
                   CAST(CHOOSE(DATEPART(WEEKDAY, Fecha), N'Lunes', N'Martes', N'Miércoles', N'Jueves',
                        N'Viernes', N'Sábado', N'Domingo') AS NVARCHAR(15)) AS NombreDia,
                   CAST(DATEPART(ISO_WEEK, Fecha) AS TINYINT)           AS SemanaAnio,
                   CAST(CASE WHEN DATEPART(WEEKDAY, Fecha) IN (6, 7) THEN 1 ELSE 0 END AS BIT) AS EsFinDeSemana
            FROM calendario
            UNION ALL                                   
            SELECT 0, NULL, 1900, 1, 1, N'Desconocido', 1, 1, N'Desconocido', 1, 0
        )
        MERGE dw.DimFecha AS d
        USING origen AS s ON d.FechaKey = s.FechaKey
        WHEN MATCHED AND (d.NombreMes <> s.NombreMes OR d.NombreDia <> s.NombreDia
                          OR d.EsFinDeSemana <> s.EsFinDeSemana) THEN
            UPDATE SET d.NombreMes = s.NombreMes, d.NombreDia = s.NombreDia,
                       d.EsFinDeSemana = s.EsFinDeSemana
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (FechaKey, Fecha, Anio, Trimestre, Mes, NombreMes, Dia, DiaSemana, NombreDia, SemanaAnio, EsFinDeSemana)
            VALUES (s.FechaKey, s.Fecha, s.Anio, s.Trimestre, s.Mes, s.NombreMes, s.Dia, s.DiaSemana,
                    s.NombreDia, s.SemanaAnio, s.EsFinDeSemana)
        OUTPUT $action INTO @acciones;

        SELECT @Insertados   = COUNT(CASE WHEN Accion = 'INSERT' THEN 1 END),
               @Actualizados = COUNT(CASE WHEN Accion = 'UPDATE' THEN 1 END)
        FROM @acciones;

        INSERT dw.EtlDimensionLog (Procedimiento, Dimension, Insertados, Actualizados, TotalFilas, DuracionMs, Estado)
        SELECT N'dw.usp_Load_DimFecha', N'dw.DimFecha', @Insertados, @Actualizados,
               (SELECT COUNT(*) FROM dw.DimFecha),
               DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME()), N'OK';

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        INSERT dw.EtlDimensionLog (Procedimiento, Dimension, Insertados, Actualizados, TotalFilas, DuracionMs, Estado, Mensaje)
        VALUES (N'dw.usp_Load_DimFecha', N'dw.DimFecha', 0, 0, 0,
                DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME()), N'ERROR', LEFT(ERROR_MESSAGE(), 2000));
        THROW;
    END CATCH
END;
GO


CREATE OR ALTER PROCEDURE dw.usp_Load_DimLote
    @Insertados   INT OUTPUT,
    @Actualizados INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @t0 DATETIME2 = SYSUTCDATETIME();
    SET @Insertados = 0; SET @Actualizados = 0;

    BEGIN TRY
        BEGIN TRAN;

        DECLARE @acciones TABLE (Accion NVARCHAR(10));

        ;WITH origen AS (
            SELECT BatchId,
                   MIN(ExtractedAt) AS FechaExtraccion,
                   COUNT(*)         AS TotalRegistros
            FROM staging.Opinion
            GROUP BY BatchId
        )
        MERGE dw.DimLote AS d
        USING origen AS s ON d.BatchId = s.BatchId
        WHEN MATCHED AND d.TotalRegistros <> s.TotalRegistros THEN
            UPDATE SET d.TotalRegistros = s.TotalRegistros, d.FechaActualiz = SYSUTCDATETIME()
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (BatchId, FechaExtraccion, TotalRegistros)
            VALUES (s.BatchId, s.FechaExtraccion, s.TotalRegistros)
        OUTPUT $action INTO @acciones;

        SELECT @Insertados   = COUNT(CASE WHEN Accion = 'INSERT' THEN 1 END),
               @Actualizados = COUNT(CASE WHEN Accion = 'UPDATE' THEN 1 END)
        FROM @acciones;

        INSERT dw.EtlDimensionLog (Procedimiento, Dimension, Insertados, Actualizados, TotalFilas, DuracionMs, Estado)
        SELECT N'dw.usp_Load_DimLote', N'dw.DimLote', @Insertados, @Actualizados,
               (SELECT COUNT(*) FROM dw.DimLote),
               DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME()), N'OK';

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        INSERT dw.EtlDimensionLog (Procedimiento, Dimension, Insertados, Actualizados, TotalFilas, DuracionMs, Estado, Mensaje)
        VALUES (N'dw.usp_Load_DimLote', N'dw.DimLote', 0, 0, 0,
                DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME()), N'ERROR', LEFT(ERROR_MESSAGE(), 2000));
        THROW;
    END CATCH
END;
GO


GRANT EXECUTE ON dw.usp_Load_DimFuente       TO etl_writer;
GRANT EXECUTE ON dw.usp_Load_DimCalificacion TO etl_writer;
GRANT EXECUTE ON dw.usp_Load_DimFecha        TO etl_writer;
GRANT EXECUTE ON dw.usp_Load_DimLote         TO etl_writer;
GO
