using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Xml;

// Opt-in, per-user interactive logon task. No password, service account, shell,
// arbitrary command line, or changes to UAC/security policy.
static class Startup {
    const string Prefix = "VCCDesktopAutostart1-";
    const string Description = "VPS Control Client interactive application startup";
    const int InteractiveToken = 3, Highest = 1, LogonTrigger = 9, ExecAction = 0;
    const int CreateOnly = 2, IgnoreNew = 2;
    const int Enabled = 0, Disabled = 1, Unavailable = 2, DifferentAccount = 3;

    [DllImport("wtsapi32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern bool WTSQuerySessionInformation(IntPtr server, int session, int info, out IntPtr buffer, out int bytes);
    [DllImport("wtsapi32.dll")] static extern void WTSFreeMemory(IntPtr buffer);

    static string SessionInfo(int field) {
        IntPtr ptr; int bytes;
        if(!WTSQuerySessionInformation(IntPtr.Zero, Process.GetCurrentProcess().SessionId, field, out ptr, out bytes))
            throw new InvalidOperationException("Interactive session not available");
        try { return Marshal.PtrToStringUni(ptr) ?? ""; }
        finally { WTSFreeMemory(ptr); }
    }
    static string SessionSid() {
        string user=SessionInfo(5), domain=SessionInfo(7);
        if(String.IsNullOrEmpty(user)) throw new InvalidOperationException("No interactive user");
        return ((SecurityIdentifier)(String.IsNullOrEmpty(domain)?new NTAccount(user):new NTAccount(domain,user)).Translate(typeof(SecurityIdentifier))).Value;
    }
    static string Sid(string name) {
        if(name.StartsWith("S-1-",StringComparison.OrdinalIgnoreCase)) return new SecurityIdentifier(name).Value;
        return ((SecurityIdentifier)new NTAccount(name).Translate(typeof(SecurityIdentifier))).Value;
    }
    static dynamic Find(dynamic root, string name) {
        try { return root.GetTask(name); }
        catch(COMException e) { if(e.ErrorCode==unchecked((int)0x80070002)) return null; throw; }
    }
    static XmlDocument TaskXml(dynamic task) {
        var xml=new XmlDocument(); xml.XmlResolver=null;
        xml.LoadXml((string)task.Definition.XmlText);
        return xml;
    }
    static XmlNamespaceManager Names(XmlDocument xml) {
        var ns=new XmlNamespaceManager(xml.NameTable);
        ns.AddNamespace("t","http://schemas.microsoft.com/windows/2004/02/mit/task");
        return ns;
    }
    static string Value(XmlDocument xml,XmlNamespaceManager ns,string xpath) {
        var node=xml.SelectSingleNode("/t:Task/"+xpath,ns);
        return node==null?"":node.InnerText;
    }
    static bool Owned(dynamic task, string exe, string sid) {
        if(task==null || (string)task.Name!=Prefix+sid) return false;
        XmlDocument xml=TaskXml(task);
        XmlNamespaceManager ns=Names(xml);
        return Value(xml,ns,"t:RegistrationInfo/t:Description")==Description &&
            xml.SelectNodes("/t:Task/t:Principals/*",ns).Count==1 &&
            xml.SelectNodes("/t:Task/t:Actions/*",ns).Count==1 &&
            xml.SelectNodes("/t:Task/t:Triggers/*",ns).Count==1 &&
            Value(xml,ns,"t:Principals/t:Principal/t:LogonType")=="InteractiveToken" &&
            Sid(Value(xml,ns,"t:Principals/t:Principal/t:UserId"))==sid &&
            String.Equals(Value(xml,ns,"t:Actions/t:Exec/t:Command"),exe,StringComparison.OrdinalIgnoreCase) &&
            Value(xml,ns,"t:Actions/t:Exec/t:Arguments")=="--startup" &&
            Sid(Value(xml,ns,"t:Triggers/t:LogonTrigger/t:UserId"))==sid;
    }
    static bool IsEnabled(dynamic task, string exe, string sid) {
        if(!Owned(task,exe,sid)) throw new InvalidOperationException("Foreign task");
        XmlDocument xml=TaskXml(task); XmlNamespaceManager ns=Names(xml);
        return (bool)task.Enabled &&
            Value(xml,ns,"t:Triggers/t:LogonTrigger/t:Enabled")!="false" &&
            Value(xml,ns,"t:Principals/t:Principal/t:RunLevel")=="HighestAvailable";
    }
    internal static dynamic Definition(dynamic service, string exe, string sid) {
        dynamic d=service.NewTask(0);
        d.RegistrationInfo.Description=Description;
        d.Principal.UserId=sid;
        d.Principal.LogonType=InteractiveToken;
        d.Principal.RunLevel=Highest;
        d.Settings.Enabled=true;
        d.Settings.MultipleInstances=IgnoreNew;
        d.Settings.ExecutionTimeLimit="PT0S";
        d.Settings.DisallowStartIfOnBatteries=false;
        d.Settings.StopIfGoingOnBatteries=false;
        d.Settings.StartWhenAvailable=false;
        dynamic t=d.Triggers.Create(LogonTrigger);
        t.UserId=sid; t.Enabled=true; t.Delay="PT5S";
        dynamic a=d.Actions.Create(ExecAction);
        a.Path=exe; a.Arguments="--startup"; a.WorkingDirectory=Path.GetDirectoryName(exe);
        return d;
    }
    static int RemoveForUninstall(dynamic root,string exe) {
        // Snapshot names first; deleting tasks while enumerating is unsafe.
        dynamic tasks=root.GetTasks(1);
        var names=new List<string>();
        foreach(dynamic item in tasks) {
            string name=(string)item.Name;
            if(name.StartsWith(Prefix,StringComparison.Ordinal)) names.Add(name);
        }
        foreach(string name in names) {
            string sid=name.Substring(Prefix.Length);
            dynamic task=Find(root,name);
            if(task==null) continue;
            if(!Owned(task,exe,sid)) return Unavailable;
            root.DeleteTask(name,0);
            if(Find(root,name)!=null) return Unavailable;
        }
        return Enabled; // uninstall success
    }
    internal static int Execute(string argument,string exe) {
        try {
            dynamic service=Activator.CreateInstance(Type.GetTypeFromProgID("Schedule.Service"));
            service.Connect();
            dynamic root=service.GetFolder("\\");
            if(argument=="--autostart-uninstall") return RemoveForUninstall(root,exe);
            using(WindowsIdentity identity=WindowsIdentity.GetCurrent()) {
                string sid=identity.User.Value;
                // Do not register a task for an alternate administrator entered at UAC.
                if(SessionSid()!=sid) return DifferentAccount;
                if(!new WindowsPrincipal(identity).IsInRole(WindowsBuiltInRole.Administrator)) return Unavailable;
                string name=Prefix+sid;
                dynamic task=Find(root,name);
                if(task!=null && !Owned(task,exe,sid)) return Unavailable;
                if(argument=="--autostart-disable") {
                    if(task!=null) root.DeleteTask(name,0);
                    return Find(root,name)==null?Disabled:Unavailable;
                }
                if(argument=="--autostart-enable") {
                    if(task!=null && !IsEnabled(task,exe,sid)) {
                        root.DeleteTask(name,0);
                        task=null;
                    }
                    if(task==null)
                        root.RegisterTaskDefinition(name,Definition(service,exe,sid),CreateOnly,sid,null,InteractiveToken,null);
                    task=Find(root,name);
                }
                else if(argument!="--autostart-status") return Unavailable;
                return task!=null && IsEnabled(task,exe,sid)?Enabled:Disabled;
            }
        } catch { return Unavailable; }
    }
}
