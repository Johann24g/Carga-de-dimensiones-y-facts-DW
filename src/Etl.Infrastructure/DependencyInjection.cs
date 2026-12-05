using Etl.Application;
using Etl.Infrastructure.Dimensions;
using Etl.Infrastructure.Extractors;
using Etl.Infrastructure.Facts;
using Etl.Infrastructure.Options;
using Etl.Infrastructure.Staging;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Options;

namespace Etl.Infrastructure;

public static class DependencyInjection
{
    /// <summary>
    /// Registra las fuentes habilitadas en configuración. Agregar una fuente nueva =
    /// una clase IExtractor + una sección de configuración + una línea aquí.
    /// </summary>
    public static IServiceCollection AddEtlInfrastructure(this IServiceCollection services, IConfiguration config)
    {
        // ---- Opciones validadas al arrancar (fail-fast con mensajes claros) ----
        services.AddOptions<ExtractionOptions>()
            .Bind(config.GetSection(ExtractionOptions.SectionName))
            .Validate(o => o.IntervalMinutes > 0, "Extraction:IntervalMinutes debe ser > 0.")
            .ValidateOnStart();

        services.AddOptions<CsvOptions>()
            .Bind(config.GetSection(CsvOptions.SectionName))
            .Validate(o => !o.Enabled || !string.IsNullOrWhiteSpace(o.FilePath),
                "Sources:Csv:FilePath es obligatorio cuando la fuente CSV está habilitada.")
            .ValidateOnStart();

        services.AddOptions<DatabaseOptions>()
            .Bind(config.GetSection(DatabaseOptions.SectionName))
            .Validate(o => !o.Enabled || (!string.IsNullOrWhiteSpace(o.ConnectionString)
                                          && !string.IsNullOrWhiteSpace(o.Query)),
                "Sources:Database:ConnectionString y Query son obligatorios cuando la fuente BD está habilitada. " +
                "Configure la cadena con User Secrets o la variable de entorno Sources__Database__ConnectionString.")
            .ValidateOnStart();

        services.AddOptions<ApiOptions>()
            .Bind(config.GetSection(ApiOptions.SectionName))
            .Validate(o => !o.Enabled || (Uri.IsWellFormedUriString(o.BaseUrl, UriKind.Absolute)
                                          && !string.IsNullOrWhiteSpace(o.Endpoint)),
                "Sources:Api:BaseUrl (URL absoluta) y Endpoint son obligatorios cuando la fuente API está habilitada.")
            .ValidateOnStart();

        services.AddOptions<StagingOptions>()
            .Bind(config.GetSection(StagingOptions.SectionName))
            .Validate(o => o.Mode is "Json" or "Sql", "Staging:Mode debe ser 'Json' o 'Sql'.")
            .Validate(o => o.Mode != "Sql" || !string.IsNullOrWhiteSpace(o.ConnectionString),
                "Staging:ConnectionString es obligatorio cuando Staging:Mode = Sql.")
            .ValidateOnStart();

        // Dimensiones del DW: solo tienen sentido si staging está en SQL (mismo servidor/BD analítica).
        services.AddOptions<DimensionOptions>()
            .Bind(config.GetSection(DimensionOptions.SectionName))
            .Validate(o => !o.Enabled || o.Procedures.Count > 0,
                "Dimensions:Procedures no puede estar vacío cuando Dimensions:Enabled = true.")
            .Validate(o => o.Procedures.All(p => System.Text.RegularExpressions.Regex.IsMatch(p, @"^[A-Za-z_]\w*\.[A-Za-z_]\w*$")),
                "Dimensions:Procedures solo acepta nombres con formato esquema.procedimiento.")
            .Validate(o => o.CommandTimeoutSeconds > 0, "Dimensions:CommandTimeoutSeconds debe ser > 0.")
            .ValidateOnStart();

        // Hechos del DW: se cargan después de las dimensiones, desde staging (misma BD analítica).
        services.AddOptions<FactOptions>()
            .Bind(config.GetSection(FactOptions.SectionName))
            .Validate(o => !o.Enabled || o.Procedures.Count > 0,
                "Facts:Procedures no puede estar vacío cuando Facts:Enabled = true.")
            .Validate(o => o.Procedures.All(p => System.Text.RegularExpressions.Regex.IsMatch(p, @"^[A-Za-z_]\w*\.[A-Za-z_]\w*$")),
                "Facts:Procedures solo acepta nombres con formato esquema.procedimiento.")
            .Validate(o => o.CommandTimeoutSeconds > 0, "Facts:CommandTimeoutSeconds debe ser > 0.")
            .ValidateOnStart();

        // ---- Fuentes (solo las habilitadas) ----
        var csv = config.GetSection(CsvOptions.SectionName).Get<CsvOptions>() ?? new CsvOptions();
        var db = config.GetSection(DatabaseOptions.SectionName).Get<DatabaseOptions>() ?? new DatabaseOptions();
        var api = config.GetSection(ApiOptions.SectionName).Get<ApiOptions>() ?? new ApiOptions();

        if (csv.Enabled)
            services.AddTransient<IExtractor, CsvExtractor>();

        if (db.Enabled)
            services.AddTransient<IExtractor, DatabaseExtractor>();

        if (api.Enabled)
        {
            // HttpClient tipado vía IHttpClientFactory: reutiliza conexiones y respeta cambios de DNS.
            services.AddHttpClient<ApiExtractor>((sp, client) =>
            {
                var o = sp.GetRequiredService<IOptions<ApiOptions>>().Value;
                client.BaseAddress = new Uri(o.BaseUrl);
                client.Timeout = TimeSpan.FromSeconds(o.TimeoutSeconds);
                if (!string.IsNullOrWhiteSpace(o.ApiKey))
                    client.DefaultRequestHeaders.Add(o.ApiKeyHeader, o.ApiKey);
            });
            services.AddTransient<IExtractor>(sp => sp.GetRequiredService<ApiExtractor>());
        }

        // ---- Destino staging ----
        var staging = config.GetSection(StagingOptions.SectionName).Get<StagingOptions>() ?? new StagingOptions();
        if (staging.Mode == "Sql")
            services.AddSingleton<IStagingWriter, SqlStagingWriter>();
        else
            services.AddSingleton<IStagingWriter, JsonFileStagingWriter>();

        // ---- Cargador de dimensiones (ADO.NET + procedimientos almacenados) ----
        var dims = config.GetSection(DimensionOptions.SectionName).Get<DimensionOptions>() ?? new DimensionOptions();
        if (dims.Enabled)
        {
            if (staging.Mode != "Sql" && string.IsNullOrWhiteSpace(dims.ConnectionString))
                throw new InvalidOperationException(
                    "Dimensions:Enabled requiere Staging:Mode = Sql o una Dimensions:ConnectionString propia.");
            services.AddSingleton<IDimensionLoader, SqlDimensionLoader>();
        }

        // ---- Cargador de hechos (ADO.NET + procedimientos almacenados) ----
        var facts = config.GetSection(FactOptions.SectionName).Get<FactOptions>() ?? new FactOptions();
        if (facts.Enabled)
        {
            if (staging.Mode != "Sql" && string.IsNullOrWhiteSpace(facts.ConnectionString))
                throw new InvalidOperationException(
                    "Facts:Enabled requiere Staging:Mode = Sql o una Facts:ConnectionString propia.");
            services.AddSingleton<IFactLoader, SqlFactLoader>();
        }

        // Orquestador con ciclo de vida "scoped": el Worker crea un scope por ciclo.
        services.AddScoped<ExtractionOrchestrator>();

        return services;
    }
}
