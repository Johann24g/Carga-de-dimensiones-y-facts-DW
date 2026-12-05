using System.Data;
using System.Diagnostics;
using Etl.Application;
using Etl.Application.Models;
using Etl.Infrastructure.Options;
using Microsoft.Data.SqlClient;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace Etl.Infrastructure.Facts;

/// <summary>
/// Consume con ADO.NET los procedimientos almacenados que cargan las tablas de hechos.
/// Cada procedimiento devuelve tres parámetros OUTPUT: @Insertados, @Actualizados y @Omitidos
/// (duplicadas o sin cambios, que no hizo falta cargar).
/// </summary>
public sealed class SqlFactLoader : IFactLoader
{
    private readonly FactOptions _options;
    private readonly string _connectionString;
    private readonly ILogger<SqlFactLoader> _logger;

    public SqlFactLoader(
        IOptions<FactOptions> options,
        IOptions<StagingOptions> staging,
        ILogger<SqlFactLoader> logger)
    {
        _options = options.Value;
        _logger = logger;
        _connectionString = string.IsNullOrWhiteSpace(_options.ConnectionString)
            ? staging.Value.ConnectionString
            : _options.ConnectionString;
    }

    public async Task<IReadOnlyList<FactLoadResult>> LoadAllAsync(CancellationToken cancellationToken)
    {
        var results = new List<FactLoadResult>();

        await using var conn = new SqlConnection(_connectionString);
        await conn.OpenAsync(cancellationToken);

        foreach (var procedure in _options.Procedures)
        {
            cancellationToken.ThrowIfCancellationRequested();
            var result = await ExecuteProcedureAsync(conn, procedure, cancellationToken);
            results.Add(result);

            if (result.Success)
                _logger.LogInformation(
                    "[FACT] {Procedure} OK: insertados={Inserted} actualizados={Updated} omitidos={Skipped} en {Ms} ms",
                    result.Procedure, result.Inserted, result.Updated, result.Skipped, (long)result.Elapsed.TotalMilliseconds);
            else
                _logger.LogError("[FACT] {Procedure} FALLÓ en {Ms} ms: {Error}",
                    result.Procedure, (long)result.Elapsed.TotalMilliseconds, result.Error);
        }

        return results;
    }

    private async Task<FactLoadResult> ExecuteProcedureAsync(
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
            var skipped = new SqlParameter("@Omitidos", SqlDbType.Int) { Direction = ParameterDirection.Output };
            cmd.Parameters.Add(inserted);
            cmd.Parameters.Add(updated);
            cmd.Parameters.Add(skipped);

            await cmd.ExecuteNonQueryAsync(ct);

            return new FactLoadResult(procedure, true,
                inserted.Value is int i ? i : 0,
                updated.Value is int u ? u : 0,
                skipped.Value is int s ? s : 0,
                sw.Elapsed);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            return new FactLoadResult(procedure, false, 0, 0, 0, sw.Elapsed, ex.Message);
        }
    }
}
