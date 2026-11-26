namespace Etl.Application.Models;

/// <summary>Resultado de ejecutar el procedimiento almacenado de una dimensión.</summary>
public sealed record DimensionLoadResult(
    string Procedure,
    bool Success,
    int Inserted,
    int Updated,
    TimeSpan Elapsed,
    string? Error = null);
