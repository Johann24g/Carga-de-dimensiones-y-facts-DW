
USE OpinionesDW;
GO


SELECT
    (SELECT COUNT(*) FROM staging.Opinion)                                   AS FilasEnStaging,
    (SELECT COUNT(*) FROM (SELECT DISTINCT UPPER(LTRIM(RTRIM(Source))) AS S, ExternalId AS E
                           FROM staging.Opinion) u)                          AS OpinionesUnicas,
    (SELECT COUNT(*) FROM dw.FactOpinion)                                    AS FilasEnFactOpinion;
GO


SELECT ClaveNegocio, COUNT(*) AS Veces
FROM dw.FactOpinion
GROUP BY ClaveNegocio
HAVING COUNT(*) > 1;
GO


SELECT w.Entidad, w.UltimoStagingId, (SELECT MAX(Id) FROM staging.Opinion) AS MaxIdStaging, w.FechaActualiz
FROM dw.EtlWatermark w;
GO


SELECT TOP (10) * FROM dw.EtlFactLog ORDER BY LogId DESC;
GO


SELECT
    SUM(CASE WHEN f.FuenteKey       IS NULL THEN 1 ELSE 0 END) AS SinFuente,
    SUM(CASE WHEN c.CalificacionKey IS NULL THEN 1 ELSE 0 END) AS SinCalificacion,
    SUM(CASE WHEN d.FechaKey        IS NULL THEN 1 ELSE 0 END) AS SinFecha,
    SUM(CASE WHEN l.LoteKey         IS NULL THEN 1 ELSE 0 END) AS SinLote
FROM dw.FactOpinion h
LEFT JOIN dw.DimFuente       f ON f.FuenteKey       = h.FuenteKey
LEFT JOIN dw.DimCalificacion c ON c.CalificacionKey = h.CalificacionKey
LEFT JOIN dw.DimFecha        d ON d.FechaKey        = h.FechaKey
LEFT JOIN dw.DimLote         l ON l.LoteKey         = h.LoteKey;
GO


SELECT TOP (15)
       h.OpinionKey, h.ClaveNegocio, f.Nombre AS Fuente, k.Descripcion AS Calificacion,
       k.Sentimiento, d.Fecha, h.Calificacion AS Rating, h.LongitudTexto, h.CantidadOpiniones
FROM dw.FactOpinion h
JOIN dw.DimFuente       f ON f.FuenteKey       = h.FuenteKey
JOIN dw.DimCalificacion k ON k.CalificacionKey = h.CalificacionKey
JOIN dw.DimFecha        d ON d.FechaKey        = h.FechaKey
ORDER BY h.OpinionKey;
GO


SELECT f.Nombre AS Fuente, k.Sentimiento,
       SUM(h.CantidadOpiniones) AS Opiniones,
       AVG(CAST(h.Calificacion AS FLOAT)) AS PromedioRating
FROM dw.FactOpinion h
JOIN dw.DimFuente       f ON f.FuenteKey       = h.FuenteKey
JOIN dw.DimCalificacion k ON k.CalificacionKey = h.CalificacionKey
GROUP BY f.Nombre, k.Sentimiento
ORDER BY f.Nombre, k.Sentimiento;
GO
