namespace SnapFlow.Windows;

internal static class CliProgram
{
    [STAThread]
    private static int Main(string[] args)
    {
        ApplicationConfiguration.Initialize();
        return AgentCLI.Run(args);
    }
}
