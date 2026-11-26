using System.Data;
using System.Diagnostics;
using Etl.Application;
using Etl.Application.Models;
using Etl.Infrastructure.Options;
using Microsoft.Data.SqlClient;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace Etl.Infrastructure.Dimensions;

/// <summary>
/// Consume con ADO.NET los procedimientos almacenados que cargan las dimensiones del DW.
/// Cada procedimiento recibe/devuelve parámetros OUTPUT (@Insertados, @Actualizados) y maneja
/// su propia transacción; aquí solo se invoca, se mide y se registra el resultado.
/// </summary>
public sealed class SqlDimensionLoader : IDimensionLoader
{
    private readonly DimensionOptions _options;
    private readonly string _connectionString;
    private readonly ILogger<SqlDimensionLoader> _logger;

    public SqlDimensionLoader(
        IOptions<DimensionOptions> options,
        IOptions<StagingOptions> staging,
        ILogger<SqlDimensionLoader> logger)
    {
        _options = options.Value;
        _logger = logger;
        _connectionString = string.IsNullOrWhiteSpace(_options.ConnectionString)
            ? staging.Value.ConnectionString
            : _options.ConnectionString;
    }

    public async Task<IReadOnlyList<DimensionLoadResult>> LoadAllAsync(CancellationToken cancellationToken)
    {
        var results = new List<DimensionLoadResult>();

        await using var conn = new SqlConnection(_connectionString);
        await conn.OpenAsync(cancellationToken);

        // Secuencial y en el orden configurado: las dimensiones son independientes entre sí,
        // pero así el log es legible y se evita contención sobre la tabla de bitácora.
        foreach (var procedure in _options.Procedures)
        {
            cancellationToken.ThrowIfCancellationRequested();
            var result = await ExecuteProcedureAsync(conn, procedure, cancellationToken);
            results.Add(result);

            if (result.Success)
                _logger.LogInformation("[DIM] {Procedure} OK: insertados={Inserted} actualizados={Updated} en {Ms} ms",
                    result.Procedure, result.Inserted, result.Updated, (long)result.Elapsed.TotalMilliseconds);
            else
                _logger.LogError("[DIM] {Procedure} FALLÓ en {Ms} ms: {Error}",
                    result.Procedure, (long)result.Elapsed.TotalMilliseconds, result.Error);
        }

        return results;
    }

    private async Task<DimensionLoadResult> ExecuteProcedureAsync(
        SqlConnection conn, string procedure, CancellationToken ct)
    {
        var sw = Stopwatch.StartNew();
        try
        {
            await using var cmd = new SqlCommand(procedure, conn)
            {
                CommandType = CommandType.StoredProcedure,   // nombre del SP, nunca SQL concatenado
                CommandTimeout = _options.CommandTimeoutSeconds
            };

            var inserted = new SqlParameter("@Insertados", SqlDbType.Int) { Direction = ParameterDirection.Output };
            var updated = new SqlParameter("@Actualizados", SqlDbType.Int) { Direction = ParameterDirection.Output };
            cmd.Parameters.Add(inserted);
            cmd.Parameters.Add(updated);

            await cmd.ExecuteNonQueryAsync(ct);

            return new DimensionLoadResult(procedure, true,
                inserted.Value is int i ? i : 0,
                updated.Value is int u ? u : 0,
                sw.Elapsed);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            // Un fallo en una dimensión no impide cargar las demás.
            return new DimensionLoadResult(procedure, false, 0, 0, sw.Elapsed, ex.Message);
        }
    }
}
