using System;
using System.Security.Principal;
using System.Xml;
class StartupTest {
    static void Check(bool ok) { if(!ok) throw new Exception("Startup definition check failed"); }
    static int Main() {
        dynamic service=Activator.CreateInstance(Type.GetTypeFromProgID("Schedule.Service"));
        service.Connect();
        string sid=WindowsIdentity.GetCurrent().User.Value;
        string exe=@"C:\Program Files\VPS Control Client\VPS-Control-Client.exe";
        dynamic d=Startup.Definition(service,exe,sid);
        var xml=new XmlDocument(); xml.LoadXml((string)d.XmlText);
        var ns=new XmlNamespaceManager(xml.NameTable);
        ns.AddNamespace("t","http://schemas.microsoft.com/windows/2004/02/mit/task");
        Func<string,string> value=path=>xml.SelectSingleNode("/t:Task/"+path,ns).InnerText;
        Check(value("t:Principals/t:Principal/t:LogonType")=="InteractiveToken");
        Check(value("t:Principals/t:Principal/t:RunLevel")=="HighestAvailable");
        Check(value("t:Actions/t:Exec/t:Command")==exe);
        Check(value("t:Actions/t:Exec/t:Arguments")=="--startup");
        Check(value("t:Settings/t:ExecutionTimeLimit")=="PT0S");
        Check(xml.SelectNodes("/t:Task/t:Triggers/t:LogonTrigger",ns).Count==1);
        Check(xml.SelectNodes("/t:Task/t:Actions/*",ns).Count==1);
        Console.WriteLine("WINDOWS AUTOSTART TASK DEFINITION PASS (NO REGISTRATION)");
        return 0;
    }
}
