using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Text;
using System.Windows.Forms;

[assembly: AssemblyTitle("GTNH Migrator")]
[assembly: AssemblyDescription("GTNH instance migration tool launcher")]
[assembly: AssemblyProduct("GTNH Migrator")]
[assembly: AssemblyVersion("0.5.8.0")]
[assembly: AssemblyFileVersion("0.5.8.0")]

namespace GtnhMigrator
{
    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            string baseDir = AppDomain.CurrentDomain.BaseDirectory;
            string script = Path.Combine(baseDir, @"src\GtnhMigrator.Gui.ps1");
            string systemRoot = Environment.GetFolderPath(Environment.SpecialFolder.System);
            string powershell = Path.Combine(systemRoot, @"WindowsPowerShell\v1.0\powershell.exe");

            if (!File.Exists(script))
            {
                MessageBox.Show(
                    "Не найден файл интерфейса:\n" + script + "\n\nРаспакуйте архив GTNH Migrator целиком.",
                    "GTNH Migrator",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error);
                return 2;
            }

            StringBuilder commandLine = new StringBuilder();
            commandLine.Append("-NoLogo -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File ");
            commandLine.Append(QuoteArgument(script));
            for (int i = 0; i < args.Length; i++)
            {
                commandLine.Append(' ');
                commandLine.Append(QuoteArgument(args[i]));
            }

            try
            {
                ProcessStartInfo startInfo = new ProcessStartInfo();
                startInfo.FileName = powershell;
                startInfo.Arguments = commandLine.ToString();
                startInfo.UseShellExecute = false;
                startInfo.CreateNoWindow = true;
                startInfo.WorkingDirectory = baseDir;
                Process.Start(startInfo);
                return 0;
            }
            catch (Exception ex)
            {
                MessageBox.Show(
                    "Не удалось запустить интерфейс GTNH Migrator.\n\n" + ex.Message,
                    "GTNH Migrator",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error);
                return 1;
            }
        }

        private static string QuoteArgument(string value)
        {
            if (value == null) value = string.Empty;
            StringBuilder result = new StringBuilder();
            result.Append('"');
            int backslashes = 0;
            for (int i = 0; i < value.Length; i++)
            {
                char c = value[i];
                if (c == '\\')
                {
                    backslashes++;
                    continue;
                }
                if (c == '"')
                {
                    result.Append('\\', backslashes * 2 + 1);
                    result.Append('"');
                    backslashes = 0;
                    continue;
                }
                result.Append('\\', backslashes);
                backslashes = 0;
                result.Append(c);
            }
            result.Append('\\', backslashes * 2);
            result.Append('"');
            return result.ToString();
        }
    }
}
