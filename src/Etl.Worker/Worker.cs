using Etl.Application;
using Etl.Application.Models;
using Microsoft.Extensions.Options;

namespace Etl.Worker;

/// <summary>
/// BackgroundService que ejecuta el ciclo de extracción periódicamente.
/// Crea un scope de DI por ciclo para resolver extractores y HttpClient frescos.
/// </summary>
public sealed class Worker(
    IServiceScopeFactory scopeFactory,
    IOptions<ExtractionOptions> options,
    IHostApplicationLifetime lifetime,
    ILogger<Worker> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        var opt = options.Value;
        logger.LogInformation("Worker ETL iniciado. Intervalo={Interval} min, RunOnce={RunOnce}",
            opt.IntervalMinutes, opt.RunOnce);

        try
        {
            while (!stoppingToken.IsCancellationRequested)
            {
                try
                {
                    using var scope = scopeFactory.CreateScope();
                    var orchestrator = scope.ServiceProvider.GetRequiredService<ExtractionOrchestrator>();
                    var extraction = await orchestrator.RunAsync(stoppingToken);

                    // Fase 2: con los datos ya en staging, cargar las dimensiones del DW (si está habilitado).
                    var dimensionsOk = await LoadDimensionsAsync(scope.ServiceProvider, extraction, stoppingToken);

                    // Fase 3: con las dimensiones listas, cargar las tablas de hechos (solo lo necesario).
                    await LoadFactsAsync(scope.ServiceProvider, dimensionsOk, stoppingToken);
                }
                catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
                {
                    break;
                }
                catch (Exception ex)
                {
                    // Nunca dejar que un error tumbe el servicio: se registra y se espera al siguiente ciclo.
                    logger.LogError(ex, "Error inesperado en el ciclo ETL");
                }

                if (opt.RunOnce) break;

                logger.LogInformation("Próxima ejecución en {Interval} min", opt.IntervalMinutes);
                await Task.Delay(TimeSpan.FromMinutes(opt.IntervalMinutes), stoppingToken);
            }
        }
        catch (OperationCanceledException)
        {
            // Apagado normal del host.
        }

        if (opt.RunOnce)
            lifetime.StopApplication();
    }

    private async Task<bool> LoadDimensionsAsync(
        IServiceProvider services, IReadOnlyList<ExtractionResult> extraction, CancellationToken ct)
    {
        var loader = services.GetService<IDimensionLoader>();
        if (loader is null) return true;   // Dimensions:Enabled = false: nada que cargar ni que impida los hechos

        if (!extraction.Any(r => r.Success))
        {
            logger.LogWarning("Ninguna fuente se extrajo correctamente; se omite la carga de dimensiones.");
            return false;
        }

        logger.LogInformation("Cargando dimensiones del Data Warehouse...");
        var results = await loader.LoadAllAsync(ct);
        logger.LogInformation("Dimensiones: {Ok}/{Total} cargadas correctamente; insertados={Ins} actualizados={Upd}",
            results.Count(r => r.Success), results.Count, results.Sum(r => r.Inserted), results.Sum(r => r.Updated));
        return results.All(r => r.Success);
    }

    private async Task LoadFactsAsync(IServiceProvider services, bool dimensionsOk, CancellationToken ct)
    {
        var loader = services.GetService<IFactLoader>();
        if (loader is null) return;   // Facts:Enabled = false

        // Los hechos guardan claves de las dimensiones: sin dimensiones completas no se carga nada.
        if (!dimensionsOk)
        {
            logger.LogWarning("Las dimensiones no se cargaron completas; se omite la carga de hechos.");
            return;
        }

        logger.LogInformation("Cargando tablas de hechos del Data Warehouse...");
        var results = await loader.LoadAllAsync(ct);
        logger.LogInformation(
            "Hechos: {Ok}/{Total} cargados correctamente; insertados={Ins} actualizados={Upd} omitidos={Skp}",
            results.Count(r => r.Success), results.Count,
            results.Sum(r => r.Inserted), results.Sum(r => r.Updated), results.Sum(r => r.Skipped));
    }
}
