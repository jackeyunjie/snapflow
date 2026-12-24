namespace SnapFlow.Windows;

internal static class CliProgram
{
    [STAThread]
    private static async Task<int> Main(string[] args)
    {
#if NETFRAMEWORK
        LegacyStartup.InitializeForNetFramework();
#else
        ApplicationConfiguration.Initialize();
#endif
        return await AgentCLI.Run(args);
    }
}
