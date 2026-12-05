using Etl.Application.Models;

namespace Etl.Application;

/// <summary>
/// Carga las tablas de hechos del Data Warehouse a partir de staging y de las dimensiones ya cargadas.
/// La implementación vive en Infrastructure (ADO.NET + procedimientos almacenados).
/// </summary>
public interface IFactLoader
{
    /// <summary>
    /// Ejecuta en orden todas las cargas de hechos configuradas. Cada carga es incremental:
    /// solo procesa lo nuevo y omite duplicados y registros sin cambios.
    /// </summary>
    Task<IReadOnlyList<FactLoadResult>> LoadAllAsync(CancellationToken cancellationToken);
}
