using Etl.Application.Models;

namespace Etl.Application;

/// <summary>
/// Carga las dimensiones del Data Warehouse a partir de lo que ya está en staging.
/// La implementación vive en Infrastructure (ADO.NET + procedimientos almacenados),
/// de modo que la capa Application no conoce SQL Server.
/// </summary>
public interface IDimensionLoader
{
    /// <summary>
    /// Ejecuta en orden todas las cargas de dimensiones configuradas. Un fallo en una
    /// dimensión se reporta en su resultado y no impide cargar las demás.
    /// </summary>
    Task<IReadOnlyList<DimensionLoadResult>> LoadAllAsync(CancellationToken cancellationToken);
}
