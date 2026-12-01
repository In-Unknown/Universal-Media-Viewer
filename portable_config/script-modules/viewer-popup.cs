using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using System.Web.Script.Serialization;

class Popup {
    public class Entry {
        public string title {get;set;}
        public string hint {get;set;}
        public bool check {get;set;}
        public bool disabled {get;set;}
        public int action {get;set;}
        public Entry[] children {get;set;}
    }
    [StructLayout(LayoutKind.Sequential)] struct Pt {public int X,Y;}
    [StructLayout(LayoutKind.Sequential)] struct Rect {public int L,T,R,B;}
    [StructLayout(LayoutKind.Sequential)] struct Monitor {public int Size; public Rect Screen,Work; public int Flags;}
    [StructLayout(LayoutKind.Sequential)] struct Margins {public int L,R,T,B;}
    [DllImport("user32")] static extern bool GetCursorPos(out Pt p);
    [DllImport("user32")] static extern IntPtr MonitorFromPoint(Pt p,int flags);
    [DllImport("user32",CharSet=CharSet.Unicode)] static extern bool GetMonitorInfo(IntPtr h,ref Monitor m);
    [DllImport("shcore")] static extern int GetDpiForMonitor(IntPtr h,int type,out uint x,out uint y);
    [DllImport("user32")] static extern bool SetWindowPos(IntPtr h,IntPtr after,int x,int y,int w,int height,int flags);
    [DllImport("dwmapi")] static extern int DwmSetWindowAttribute(IntPtr h,int attr,ref int val,int size);
    [DllImport("dwmapi")] static extern int DwmExtendFrameIntoClientArea(IntPtr h,ref Margins m);
    [StructLayout(LayoutKind.Sequential)] struct Accent {public int State,Flags,Color,Animation;}
    [StructLayout(LayoutKind.Sequential)] struct Composition {public int Attribute; public IntPtr Data; public int Size;}
    [DllImport("user32")] static extern bool SetWindowCompositionAttribute(IntPtr h,ref Composition data);
    [DllImport("gdi32",EntryPoint="CreateRoundRectRgn")] static extern IntPtr RoundRegion(int a,int b,int c,int d,int e,int f);
    [DllImport("gdi32")] static extern bool DeleteObject(IntPtr obj);
    [DllImport("user32")] static extern int SetWindowRgn(IntPtr hwnd,IntPtr region,bool redraw);
    [DllImport("user32")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32")] static extern bool IsIconic(IntPtr h);

    static readonly List<Panel> chain=new List<Panel>();
    static readonly Brush normal=Brushes.Transparent, hover=Brush(54,255,255,255);
    static Brush Brush(byte a,byte r,byte g,byte b){return new SolidColorBrush(Color.FromArgb(a,r,g,b));}
    static IntPtr owner;
    static Rect work;
    static double scale;
    static int answer;
    static int Px(double v){return (int)Math.Round(v*scale);}
    static void Trim(int count){
        while(chain.Count>count){var p=chain[chain.Count-1];chain.RemoveAt(chain.Count-1);p.Close();}
    }
    static bool Glass(IntPtr h){
        var m=new Margins{L=-1};DwmExtendFrameIntoClientArea(h,ref m);
        int dark=1,round=2,acrylic=3;
        DwmSetWindowAttribute(h,20,ref dark,4);
        DwmSetWindowAttribute(h,33,ref round,4);
        if(DwmSetWindowAttribute(h,38,ref acrylic,4)==0)return true;
        var accent=new Accent{State=4,Color=unchecked((int)0xb8242424)};
        var data=new Composition{Attribute=19,Size=Marshal.SizeOf(typeof(Accent))};
        data.Data=Marshal.AllocHGlobal(data.Size);
        try{Marshal.StructureToPtr(accent,data.Data,false);return SetWindowCompositionAttribute(h,ref data);}
        finally{Marshal.FreeHGlobal(data.Data);}
    }
    class Panel:Window {
        readonly Entry[] entries;
        readonly List<Border> rows=new List<Border>();
        readonly ScrollViewer scroll=new ScrollViewer();
        readonly int depth;
        int selected=-1,expanded=-1;
        public Panel(Entry[] list,int level,int anchorX,int anchorY){
            entries=list;depth=level;
            WindowStyle=WindowStyle.None;ResizeMode=ResizeMode.NoResize;ShowInTaskbar=false;
            WindowStartupLocation=WindowStartupLocation.Manual;Background=Brushes.Transparent;
            Width=Math.Min(276,(work.R-work.L)/scale);Height=Math.Min(18+34*entries.Length,(work.B-work.T)/scale);
            var frame=new Border{CornerRadius=new CornerRadius(9),BorderThickness=new Thickness(1),
                BorderBrush=Brush(130,133,133,133),Background=Brush(160,36,36,36),Padding=new Thickness(4,8,4,8)};
            scroll.VerticalScrollBarVisibility=ScrollBarVisibility.Hidden;
            scroll.HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled;
            scroll.ScrollChanged+=(s,e)=>UpdateFade();
            scroll.PreviewMouseWheel+=Wheel;
            var stack=new StackPanel();scroll.Content=stack;frame.Child=scroll;Content=frame;
            for(int i=0;i<entries.Length;i++){
                var e=entries[i];int index=i;
                var row=new Border{Height=34,CornerRadius=new CornerRadius(5),Background=normal};
                var grid=new DockPanel{Margin=new Thickness(9,0,11,0)};
                var mark=Label(e.check?"✓":"",16,Brush(255,151,206,72));mark.Width=22;
                DockPanel.SetDock(mark,Dock.Left);grid.Children.Add(mark);
                var hint=Label(e.children!=null?"›":e.hint,e.children!=null?23:14,Brush(255,187,187,187));
                DockPanel.SetDock(hint,Dock.Right);grid.Children.Add(hint);
                grid.Children.Add(Label(e.title,18,e.disabled?Brushes.Gray:Brush(255,238,238,238)));
                row.Child=grid;rows.Add(row);stack.Children.Add(row);
                row.MouseEnter+=(s,a)=>Select(index,false);
                row.MouseLeftButtonUp+=(s,a)=>{a.Handled=true;Open(index,false);};
            }
            var helper=new WindowInteropHelper(this){Owner=depth==0?owner:new WindowInteropHelper(chain[depth-1]).Handle};
            IntPtr h=helper.EnsureHandle();
            var source=HwndSource.FromHwnd(h);source.CompositionTarget.BackgroundColor=Colors.Transparent;
            int width=Px(Width),height=Px(Height);
            if(depth>0 && anchorX+width>work.R)anchorX=chain[depth-1].ScreenX-width;
            ScreenX=Math.Max(work.L,Math.Min(anchorX,work.R-width));
            int y=Math.Max(work.T,Math.Min(anchorY,work.B-height));
            Left=ScreenX/scale;Top=y/scale;
            if(!Glass(h))frame.Background=Brush(255,36,36,36);
            var region=RoundRegion(0,0,width+1,height+1,Px(18),Px(18));
            if(SetWindowRgn(h,region,false)==0)DeleteObject(region);
            chain.Add(this);Show();SetWindowPos(h,IntPtr.Zero,ScreenX,y,width,height,0x14);
            Activate();Focus();
            PreviewKeyDown+=(s,a)=>{
                a.Handled=true;
                if(a.Key==Key.Escape)Trim(0);
                else if(a.Key==Key.Left && depth>0){Trim(depth);chain[depth-1].Activate();}
                else if(a.Key==Key.Up || a.Key==Key.Down)
                    Select(Math.Max(0,Math.Min(entries.Length-1,selected+(a.Key==Key.Up?-1:1))),true);
                else if(selected>=0 && (a.Key==Key.Enter || a.Key==Key.Right && entries[selected].children!=null))Open(selected,true);
                else a.Handled=false;
            };
        }
        double wheelTarget;
        static readonly DependencyProperty OffsetProperty=DependencyProperty.Register(
            "AnimatedOffset",typeof(double),typeof(Panel),new PropertyMetadata(0.0,
                (d,e)=>((Panel)d).scroll.ScrollToVerticalOffset((double)e.NewValue)));
        void Wheel(object sender,MouseWheelEventArgs e){
            e.Handled=true;
            double start=scroll.VerticalOffset;
            wheelTarget=Math.Max(0,Math.Min(scroll.ScrollableHeight,wheelTarget-e.Delta/120.0*68));
            var move=new DoubleAnimation(start,wheelTarget,TimeSpan.FromMilliseconds(140)){
                EasingFunction=new QuadraticEase{EasingMode=EasingMode.EaseOut}};
            BeginAnimation(OffsetProperty,move);
        }
        void UpdateFade(){
            if(scroll.ScrollableHeight<=0){scroll.OpacityMask=null;return;}
            double edge=Math.Min(.45,10/Math.Max(1,scroll.ViewportHeight));
            var mask=new LinearGradientBrush{StartPoint=new Point(0,0),EndPoint=new Point(0,1)};
            mask.GradientStops.Add(new GradientStop(scroll.VerticalOffset>.5?Colors.Transparent:Colors.Black,0));
            mask.GradientStops.Add(new GradientStop(Colors.Black,edge));
            mask.GradientStops.Add(new GradientStop(Colors.Black,1-edge));
            mask.GradientStops.Add(new GradientStop(scroll.ScrollableHeight-scroll.VerticalOffset>.5?Colors.Transparent:Colors.Black,1));
            scroll.OpacityMask=mask;
        }
        public int ScreenX;
        static TextBlock Label(string text,double size,Brush color){
            return new TextBlock{Text=text??"",Foreground=color,FontSize=size,FontFamily=new FontFamily("Segoe UI, Microsoft YaHei UI"),
                VerticalAlignment=VerticalAlignment.Center,TextTrimming=TextTrimming.CharacterEllipsis};
        }
        void Select(int i,bool keyboard){
            if(selected>=0)rows[selected].Background=normal;
            selected=i;rows[i].Background=hover;if(keyboard){BeginAnimation(OffsetProperty,null);rows[i].BringIntoView();wheelTarget=scroll.VerticalOffset;}
        }
        void Open(int i,bool keyboard){
            var e=entries[i];if(e.disabled)return;
            bool collapse=chain.Count>depth+1 && expanded==i;
            Trim(depth+1);expanded=-1;
            if(e.children!=null){
                if(collapse && !keyboard)return;
                var p=rows[i].PointToScreen(new Point(0,0));expanded=i;
                var sub=new Panel(e.children,depth+1,ScreenX+Px(Width),(int)p.Y-Px(9));
                if(keyboard)sub.Select(0,true);
            }else{answer=e.action;Trim(0);}
        }
    }

    [STAThread] static int Main(string[] args){
        owner=new IntPtr(long.Parse(args[0]));
        string input=System.IO.File.ReadAllText(args[1],System.Text.Encoding.UTF8);
        var entries=new JavaScriptSerializer().Deserialize<Entry[]>(input);
        if(entries==null || entries.Length==0 || !IsWindowVisible(owner))return 0;
        Pt pt;GetCursorPos(out pt);var mon=MonitorFromPoint(pt,2);var info=new Monitor{Size=Marshal.SizeOf(typeof(Monitor))};
        if(!GetMonitorInfo(mon,ref info))return 1;
        work=info.Work;uint x,y;scale=GetDpiForMonitor(mon,0,out x,out y)==0?x/96.0:1;
        var app=new Application{ShutdownMode=ShutdownMode.OnLastWindowClose};
        app.Deactivated+=(s,e)=>app.Dispatcher.BeginInvoke(new Action(()=>{
            if(!app.Dispatcher.HasShutdownStarted && chain.Count>0 && !chain.Exists(p=>p.IsActive))Trim(0);
        }));
        var watch=new DispatcherTimer{Interval=TimeSpan.FromMilliseconds(250)};
        watch.Tick+=(s,e)=>{if(!IsWindowVisible(owner)||IsIconic(owner))Trim(0);};
        app.Startup+=(s,e)=>{new Panel(entries,0,pt.X,pt.Y);watch.Start();};
        app.Run();Console.Write(answer);return 0;
    }
}
