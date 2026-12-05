
USE OpinionesDW;
GO


IF OBJECT_ID('dw.FactOpinion') IS NULL
CREATE TABLE dw.FactOpinion (
    OpinionKey       BIGINT IDENTITY(1,1) CONSTRAINT PK_FactOpinion PRIMARY KEY,
    
    FuenteKey        INT NOT NULL CONSTRAINT FK_FactOpinion_Fuente       REFERENCES dw.DimFuente(FuenteKey),
    CalificacionKey  INT NOT NULL CONSTRAINT FK_FactOpinion_Calificacion REFERENCES dw.DimCalificacion(CalificacionKey),
    FechaKey         INT NOT NULL CONSTRAINT FK_FactOpinion_Fecha        REFERENCES dw.DimFecha(FechaKey),
    LoteKey          INT NOT NULL CONSTRAINT FK_FactOpinion_Lote         REFERENCES dw.DimLote(LoteKey),
    
    ClaveNegocio     NVARCHAR(200) NOT NULL CONSTRAINT UQ_FactOpinion_Clave UNIQUE,
    
    CantidadOpiniones INT NOT NULL CONSTRAINT DF_FactOpinion_Cant DEFAULT 1,   
    Calificacion     INT NULL,                                                  
    LongitudTexto    INT NOT NULL,                                              
   
    FechaCarga       DATETIME2 NOT NULL CONSTRAINT DF_FactOpinion_Carga DEFAULT SYSUTCDATETIME(),
    FechaActualiz    DATETIME2 NULL
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_FactOpinion_Fuente')
    CREATE INDEX IX_FactOpinion_Fuente ON dw.FactOpinion (FuenteKey) INCLUDE (Calificacion);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_FactOpinion_Fecha')
    CREATE INDEX IX_FactOpinion_Fecha  ON dw.FactOpinion (FechaKey)  INCLUDE (Calificacion);
GO


IF OBJECT_ID('dw.EtlWatermark') IS NULL
CREATE TABLE dw.EtlWatermark (
    Entidad        NVARCHAR(50) NOT NULL CONSTRAINT PK_EtlWatermark PRIMARY KEY,
    UltimoStagingId BIGINT      NOT NULL,
    FechaActualiz  DATETIME2    NOT NULL CONSTRAINT DF_EtlWatermark_Fecha DEFAULT SYSUTCDATETIME()
);
GO


IF OBJECT_ID('dw.EtlFactLog') IS NULL
CREATE TABLE dw.EtlFactLog (
    LogId          BIGINT IDENTITY(1,1) CONSTRAINT PK_EtlFactLog PRIMARY KEY,
    Procedimiento  SYSNAME      NOT NULL,
    Hecho          SYSNAME      NOT NULL,
    Leidos         INT          NOT NULL,      
    Insertados     INT          NOT NULL,
    Actualizados   INT          NOT NULL,
    Omitidos       INT          NOT NULL,      
    TotalFilas     INT          NOT NULL,      
    DuracionMs     INT          NOT NULL,
    Estado         NVARCHAR(10) NOT NULL,      
    Mensaje        NVARCHAR(2000) NULL,
    FechaEjecucion DATETIME2    NOT NULL CONSTRAINT DF_EtlFactLog_Fecha DEFAULT SYSUTCDATETIME()
);
GO


CREATE OR ALTER PROCEDURE dw.usp_Load_FactOpinion
    @Insertados   INT OUTPUT,
    @Actualizados INT OUTPUT,
    @Omitidos     INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @t0 DATETIME2 = SYSUTCDATETIME();
    DECLARE @leidos INT = 0;
    SET @Insertados = 0; SET @Actualizados = 0; SET @Omitidos = 0;

    BEGIN TRY
      
        DECLARE @desde BIGINT = ISNULL((SELECT UltimoStagingId FROM dw.EtlWatermark
                                        WHERE Entidad = N'FactOpinion'), 0);
        DECLARE @hasta BIGINT = (SELECT ISNULL(MAX(Id), 0) FROM staging.Opinion);

        BEGIN TRAN;

        SELECT @leidos = COUNT(*) FROM staging.Opinion WHERE Id > @desde AND Id <= @hasta;

        
        SELECT Id, Source, ClaveNegocio, [Text], Rating, OpinionDate, BatchId
        INTO #candidatas
        FROM (
            SELECT o.Id,
                   UPPER(LTRIM(RTRIM(o.Source))) AS Source,
                   x.ClaveNegocio,
                   o.[Text], o.Rating, o.OpinionDate, o.BatchId,
                   ROW_NUMBER() OVER (PARTITION BY x.ClaveNegocio
                                      ORDER BY o.ExtractedAt DESC, o.Id DESC) AS rn
            FROM staging.Opinion o
            CROSS APPLY (SELECT UPPER(LTRIM(RTRIM(o.Source))) + N'|' +
                                ISNULL(NULLIF(LTRIM(RTRIM(o.ExternalId)), N''),
                                       N'#' + CONVERT(NVARCHAR(64), HASHBYTES('SHA2_256', o.[Text]), 2)) AS ClaveNegocio) x
            WHERE o.Id > @desde AND o.Id <= @hasta
        ) c
        WHERE c.rn = 1;

      
        SELECT c.ClaveNegocio,
               f.FuenteKey, k.CalificacionKey, d.FechaKey, l.LoteKey,
               c.Rating AS Calificacion,
               LEN(c.[Text]) AS LongitudTexto
        INTO #resueltas
        FROM #candidatas c
        JOIN dw.DimFuente       f ON f.Codigo   = c.Source
        JOIN dw.DimCalificacion k ON (k.Rating = c.Rating) OR (k.Rating IS NULL AND c.Rating IS NULL)
        JOIN dw.DimFecha        d ON d.FechaKey = ISNULL(CAST(CONVERT(CHAR(8), c.OpinionDate, 112) AS INT), 0)
        JOIN dw.DimLote         l ON l.BatchId  = c.BatchId;

        
		
		DECLARE @huerfanas INT = (SELECT COUNT(*) FROM #candidatas) - (SELECT COUNT(*) FROM #resueltas);
        IF @huerfanas > 0
        BEGIN
            DECLARE @msg NVARCHAR(400) = CONCAT(N'dw.usp_Load_FactOpinion: ', @huerfanas,
                N' opinion(es) no se pudieron enlazar con las dimensiones. Cargue primero las dimensiones.');
            THROW 50020, @msg, 1;
        END

       
        DECLARE @acciones TABLE (Accion NVARCHAR(10));

        MERGE dw.FactOpinion AS t
        USING #resueltas AS s ON t.ClaveNegocio = s.ClaveNegocio
        WHEN MATCHED AND (   t.FuenteKey       <> s.FuenteKey
                          OR t.CalificacionKey <> s.CalificacionKey
                          OR t.FechaKey        <> s.FechaKey
                          OR t.LongitudTexto   <> s.LongitudTexto
                          OR ISNULL(t.Calificacion, -1) <> ISNULL(s.Calificacion, -1)) THEN
            UPDATE SET t.FuenteKey = s.FuenteKey, t.CalificacionKey = s.CalificacionKey,
                       t.FechaKey = s.FechaKey, t.LoteKey = s.LoteKey,
                       t.Calificacion = s.Calificacion, t.LongitudTexto = s.LongitudTexto,
                       t.FechaActualiz = SYSUTCDATETIME()
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (FuenteKey, CalificacionKey, FechaKey, LoteKey, ClaveNegocio, Calificacion, LongitudTexto)
            VALUES (s.FuenteKey, s.CalificacionKey, s.FechaKey, s.LoteKey, s.ClaveNegocio,
                    s.Calificacion, s.LongitudTexto)
        OUTPUT $action INTO @acciones;

        SELECT @Insertados   = COUNT(CASE WHEN Accion = 'INSERT' THEN 1 END),
               @Actualizados = COUNT(CASE WHEN Accion = 'UPDATE' THEN 1 END)
        FROM @acciones;

        SET @Omitidos = @leidos - @Insertados - @Actualizados;   

        
        MERGE dw.EtlWatermark AS w
        USING (SELECT N'FactOpinion' AS Entidad, @hasta AS Id) AS s ON w.Entidad = s.Entidad
        WHEN MATCHED THEN UPDATE SET w.UltimoStagingId = s.Id, w.FechaActualiz = SYSUTCDATETIME()
        WHEN NOT MATCHED THEN INSERT (Entidad, UltimoStagingId) VALUES (s.Entidad, s.Id);

        INSERT dw.EtlFactLog (Procedimiento, Hecho, Leidos, Insertados, Actualizados, Omitidos, TotalFilas, DuracionMs, Estado)
        SELECT N'dw.usp_Load_FactOpinion', N'dw.FactOpinion', @leidos, @Insertados, @Actualizados, @Omitidos,
               (SELECT COUNT(*) FROM dw.FactOpinion),
               DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME()), N'OK';

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        INSERT dw.EtlFactLog (Procedimiento, Hecho, Leidos, Insertados, Actualizados, Omitidos, TotalFilas, DuracionMs, Estado, Mensaje)
        VALUES (N'dw.usp_Load_FactOpinion', N'dw.FactOpinion', @leidos, 0, 0, 0, 0,
                DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME()), N'ERROR', LEFT(ERROR_MESSAGE(), 2000));
        THROW;
    END CATCH
END;
GO


GRANT EXECUTE ON dw.usp_Load_FactOpinion TO etl_writer;
GO
