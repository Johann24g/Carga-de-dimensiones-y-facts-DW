namespace Etl.Application.Models;

/// <summary>Resultado de ejecutar el procedimiento almacenado de una tabla de hechos.</summary>
public sealed record FactLoadResult(
    string Procedure,
    bool Success,
    int Inserted,
    int Updated,
    int Skipped,
    TimeSpan Elapsed,
    string? Error = null);
