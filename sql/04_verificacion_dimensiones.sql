
USE OpinionesDW;
GO

-- 1. Prueba manual de los procedimientos 
DECLARE @i INT, @u INT;
EXEC dw.usp_Load_DimFuente       @Insertados = @i OUTPUT, @Actualizados = @u OUTPUT; SELECT 'DimFuente' AS Dimension, @i AS Insertados, @u AS Actualizados;
EXEC dw.usp_Load_DimCalificacion @Insertados = @i OUTPUT, @Actualizados = @u OUTPUT; SELECT 'DimCalificacion', @i, @u;
EXEC dw.usp_Load_DimFecha        @Insertados = @i OUTPUT, @Actualizados = @u OUTPUT; SELECT 'DimFecha', @i, @u;
EXEC dw.usp_Load_DimLote         @Insertados = @i OUTPUT, @Actualizados = @u OUTPUT; SELECT 'DimLote', @i, @u;
GO

-- 2. Conteo por dimensión
SELECT 'dw.DimFuente'       AS Tabla, COUNT(*) AS Filas FROM dw.DimFuente       UNION ALL
SELECT 'dw.DimCalificacion',          COUNT(*)          FROM dw.DimCalificacion UNION ALL
SELECT 'dw.DimFecha',                 COUNT(*)          FROM dw.DimFecha        UNION ALL
SELECT 'dw.DimLote',                  COUNT(*)          FROM dw.DimLote;
GO

-- 3. Contenido de las dimensiones
SELECT * FROM dw.DimFuente       ORDER BY FuenteKey;
SELECT * FROM dw.DimCalificacion ORDER BY CalificacionKey;
SELECT TOP (15) * FROM dw.DimFecha ORDER BY FechaKey;
SELECT * FROM dw.DimLote         ORDER BY LoteKey;
GO

-- 4. Bitácora de cargas
SELECT TOP (20) * FROM dw.EtlDimensionLog ORDER BY LogId DESC;
GO

-- 5. Integridad: toda opinión de staging debe poder resolverse contra las dimensiones
SELECT
    SUM(CASE WHEN f.FuenteKey       IS NULL THEN 1 ELSE 0 END) AS SinFuente,
    SUM(CASE WHEN c.CalificacionKey IS NULL THEN 1 ELSE 0 END) AS SinCalificacion,
    SUM(CASE WHEN d.FechaKey        IS NULL THEN 1 ELSE 0 END) AS SinFecha,
    SUM(CASE WHEN l.LoteKey         IS NULL THEN 1 ELSE 0 END) AS SinLote
FROM staging.Opinion o
LEFT JOIN dw.DimFuente       f ON f.Codigo  = UPPER(LTRIM(RTRIM(o.Source)))
LEFT JOIN dw.DimCalificacion c ON c.Rating  = o.Rating OR (c.Rating IS NULL AND o.Rating IS NULL)
LEFT JOIN dw.DimFecha        d ON d.FechaKey = ISNULL(CAST(CONVERT(CHAR(8), o.OpinionDate, 112) AS INT), 0)
LEFT JOIN dw.DimLote         l ON l.BatchId = o.BatchId;
GO
