namespace SnapFlow.Windows;

internal static class CliProgram
{
    [STAThread]
    private static async Task<int> Main(string[] args)
    {
        ApplicationConfiguration.Initialize();
        return await AgentCLI.Run(args);
    }
}
