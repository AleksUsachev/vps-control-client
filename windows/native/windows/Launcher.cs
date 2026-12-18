using System;
using System.Diagnostics;
using System.IO;
using System.Threading;
using System.Windows.Forms;
class Launcher {
    static void Message(string s) { MessageBox.Show(s, "VPS Control Client", MessageBoxButtons.OK, MessageBoxIcon.Warning); }
    static int Run(string app, string arguments, int timeout) {
        using (Process p = Process.Start(new ProcessStartInfo(app, arguments) {
            WorkingDirectory=Path.GetDirectoryName(app), UseShellExecute=false })) {
            if (p==null) return 14;
            if(timeout<0) p.WaitForExit(); else if(!p.WaitForExit(timeout)) return 15;
            return p.ExitCode;
        }
    }
    [STAThread] static int Main(string[] args) {
        try {
            string dir=Path.GetFullPath(AppDomain.CurrentDomain.BaseDirectory).TrimEnd('\\');
            string expected=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),"VPS Control Client");
            if(!String.Equals(dir,expected,StringComparison.OrdinalIgnoreCase)) {
                Message("Install VPS Control Client in Program Files using its installer."); return 20;
            }
            string launcher=Path.Combine(dir,"VPS-Control-Client.exe");
            if(args.Length==1 && (args[0]=="--autostart-status"||args[0]=="--autostart-enable"||
                args[0]=="--autostart-disable"||args[0]=="--autostart-uninstall"))
                return Startup.Execute(args[0],launcher);
            bool startup=args.Length==1 && args[0]=="--startup";
            bool fresh;
            using(Mutex mutex = new Mutex(true,@"Global\VCCDesktopLauncher1",out fresh)) {
                if(!fresh) { if(startup) return 0; Message("VPS Control Client is already running. Use the existing window."); return 21; }
                string app=Path.Combine(dir,"vcc_client.exe");
                if(args.Length==0 || startup) Run(app,"",-1);
                else if(args.Length!=1 || args[0]!="--recover-only") return 22;
                int recovery=Run(app,"--recover",45000);
                if(recovery!=0) Message("VPN cleanup could not be confirmed. Open the installed Recovery shortcut and check Diagnostics. Do not reset another VPN or the Windows firewall.");
                return recovery;
            }
        } catch {Message("VPS Control Client could not launch or complete VPN cleanup."); return 23;}
    }
}
