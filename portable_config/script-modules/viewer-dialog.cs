using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;

// Compiled once at installation, never at screenshot time. The embedded
// manifest sets PerMonitorV2 before any native or managed window is created.
class ViewerDialog {
    class Owner : IWin32Window {
        public IntPtr Handle { get; private set; }
        delegate bool EnumProc(IntPtr h, IntPtr p);
        [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr p);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
        [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
        public Owner(int pid) {
            EnumWindows((h,p)=>{uint id; GetWindowThreadProcessId(h,out id);
                var s=new StringBuilder(256); GetClassName(h,s,256);
                if(id==pid && s.ToString().Equals("mpv",StringComparison.OrdinalIgnoreCase)){Handle=h;return false;} return true;
            },IntPtr.Zero);
        }
    }
    static void Clean(string path) {try {if(path!=null) File.Delete(path);} catch {} }
    public static void CommitCapture(string source,string destination,Process parent) {
        var wait=Stopwatch.StartNew();
        while(!File.Exists(source)) {
            if(parent.HasExited || File.Exists(source+".error") || wait.ElapsedMilliseconds>30000)
                throw new IOException("截图编码未完成");
            Thread.Sleep(20);
        }
        File.Copy(source,destination,true);
    }
    [STAThread] static int Main(string[] args) {
        Thread.CurrentThread.CurrentUICulture=CultureInfo.GetCultureInfo("zh-CN");
        Application.EnableVisualStyles();
        string source=null;
        object result=new {status="cancelled"};
        try {
            string mode=args[0];
            int pid=int.Parse(args[1]);
            var parent=Process.GetProcessById(pid);
            var owner=new Owner(pid);
            using(var watch=new System.Windows.Forms.Timer()) {
                watch.Interval=500;
                watch.Tick+=(s,e)=>{if(parent.HasExited){Clean(source);Application.Exit();Environment.Exit(0);}};
                watch.Start();
                if(mode=="save") {
                    source=args[2];
                    using(var dialog=new SaveFileDialog()) {
                        dialog.Title="保存截图";dialog.Filter="PNG 图片 (*.png)|*.png";
                        dialog.DefaultExt="png";dialog.AddExtension=true;
                        dialog.OverwritePrompt=true;dialog.RestoreDirectory=true;
                        dialog.FileName=args[3];dialog.AutoUpgradeEnabled=true;
                        if(dialog.ShowDialog(owner)==DialogResult.OK) {
                            // The file is atomically renamed here only when encoding
                            // completes. The dialog itself never waits for encoding.
                            CommitCapture(source,dialog.FileName,parent);
                            result=new {status="saved",path=dialog.FileName};
                        }
                    }
                } else {
                    using(var dialog=new OpenFileDialog()) {
                        dialog.Title=mode=="subtitle"?"打开字幕":"打开媒体文件";
                        dialog.Filter=mode=="subtitle"?"字幕文件|*.srt;*.ass;*.ssa;*.vtt;*.sub|所有文件|*.*":"媒体文件|*.mp4;*.mkv;*.avi;*.mov;*.webm;*.mpg;*.mpeg;*.rmvb;*.wmv;*.mp3;*.flac;*.jpg;*.jpeg;*.png;*.webp;*.gif;*.bmp|所有文件|*.*";
                        dialog.RestoreDirectory=true;dialog.AutoUpgradeEnabled=true;
                        if(dialog.ShowDialog(owner)==DialogResult.OK) result=new {status="opened",path=dialog.FileName};
                    }
                }
            }
        } catch(Exception e) {result=new {status="error",message=e.Message};}
        finally {Clean(source);if(source!=null) Clean(source+".error");}
        // A GUI-subsystem program has no console. Return UTF-8 through a
        // per-request file rather than relying on console codepage APIs.
        if(args.Length>0) File.WriteAllText(args[args.Length-1],new JavaScriptSerializer().Serialize(result),new UTF8Encoding(false));
        return 0;
    }
}
