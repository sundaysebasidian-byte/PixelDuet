using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text;
public static class DuetPerfNative {
  [StructLayout(LayoutKind.Sequential)]public struct P{public int X,Y;}
  [StructLayout(LayoutKind.Sequential)]public struct R{public int L,T,Rt,B;}
  [DllImport("user32",CharSet=CharSet.Unicode)]public static extern IntPtr FindWindow(string c,string n);
  [DllImport("user32",CharSet=CharSet.Unicode)]public static extern int GetWindowText(IntPtr w,StringBuilder b,int n);
  [DllImport("user32")]public static extern uint GetWindowThreadProcessId(IntPtr w,out uint id);
  [DllImport("user32")]public static extern bool IsWindowVisible(IntPtr w);
  [DllImport("user32")]public static extern bool GetWindowRect(IntPtr w,out R r);
  [DllImport("user32")]static extern bool GetClientRect(IntPtr w,out R r);
  [DllImport("user32",SetLastError=true)]static extern IntPtr OpenInputDesktop(uint flags,bool inherit,uint access);
  [DllImport("user32",SetLastError=true)]static extern bool CloseDesktop(IntPtr h);
  [DllImport("user32",CharSet=CharSet.Unicode,SetLastError=true)]static extern bool GetUserObjectInformation(IntPtr h,int index,StringBuilder name,uint bytes,out uint needed);
  [DllImport("kernel32")]static extern uint GetCurrentThreadId();
  [DllImport("user32")]static extern IntPtr GetThreadDesktop(uint id);
  public static bool DefaultInputDesktop(){
    IntPtr h=OpenInputDesktop(0,false,1); if(h==IntPtr.Zero)return false;
    try {var a=new StringBuilder(256);var b=new StringBuilder(256);uint need;
      IntPtr t=GetThreadDesktop(GetCurrentThreadId());
      return t!=IntPtr.Zero && GetUserObjectInformation(h,2,a,512,out need) && GetUserObjectInformation(t,2,b,512,out need)
         && a.ToString()=="Default" && b.ToString()=="Default";
    } finally {CloseDesktop(h);}
  }
  public static R ClientBounds(IntPtr w){R r;if(!GetClientRect(w,out r))throw new Exception("client rect unavailable");return r;}
  [DllImport("user32")]public static extern bool SetCursorPos(int x,int y);
  [DllImport("user32")]public static extern bool GetCursorPos(out P p);
  [DllImport("user32")]public static extern IntPtr WindowFromPoint(P p);
  [DllImport("user32")]public static extern bool PostMessage(IntPtr w,uint m,IntPtr a,IntPtr b);
  [DllImport("user32")]public static extern bool SetProcessDpiAwarenessContext(IntPtr c);
  [DllImport("user32")]public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
  [DllImport("user32")]public static extern bool PrintWindow(IntPtr w,IntPtr dc,uint flags);
  [DllImport("user32")]public static extern uint GetDpiForWindow(IntPtr w);
  public static int Owner(IntPtr w){uint p;GetWindowThreadProcessId(w,out p);return (int)p;}
  public static R Bounds(IntPtr w){R r;GetWindowRect(w,out r);return r;}
  public static P Cursor(){P p;GetCursorPos(out p);return p;}
  [StructLayout(LayoutKind.Sequential)]struct MI{public int Size;public R Monitor,Work;public uint Flags;}
  [DllImport("user32")]static extern IntPtr MonitorFromWindow(IntPtr h,uint flags);
  [DllImport("user32",CharSet=CharSet.Unicode)]static extern bool GetMonitorInfo(IntPtr h,ref MI m);
  public static bool MoveOutside(IntPtr a,IntPtr b,IntPtr c){
    MI m=new MI();m.Size=Marshal.SizeOf(typeof(MI));if(!GetMonitorInfo(MonitorFromWindow(a,2),ref m))return false;
    R area=m.Work;for(int i=0;i<5;i++)for(int j=0;j<5;j++){
      int x=area.L+8+(area.Rt-area.L-16)*i/4,y=area.T+8+(area.B-area.T-16)*j/4;
      P p=new P();p.X=x;p.Y=y;IntPtr h=WindowFromPoint(p);
      if(h!=a&&h!=b&&h!=c&&SetCursorPos(x,y)){P got=Cursor();h=WindowFromPoint(got);if(h!=a&&h!=b&&h!=c)return true;}
    }return false;}
  public static bool Hit(IntPtr h,int x,int y){P p=new P();p.X=x;p.Y=y;return WindowFromPoint(p)==h;}
  public static void Message(IntPtr h,uint m,int a){PostMessage(h,m,(IntPtr)a,IntPtr.Zero);}
  public static string Title(IntPtr h){var b=new StringBuilder(512);GetWindowText(h,b,b.Capacity);return b.ToString();}
  public static void Photo(IntPtr h,string path){R r=Bounds(h);using(var b=new Bitmap(r.Rt-r.L,r.B-r.T,PixelFormat.Format32bppRgb))using(var g=Graphics.FromImage(b)){IntPtr dc=g.GetHdc();bool ok;try{ok=PrintWindow(h,dc,1);}finally{g.ReleaseHdc(dc);}if(!ok)throw new Exception("PrintWindow failed");b.Save(path,ImageFormat.Png);}}
  public delegate bool E(IntPtr w,IntPtr p);
  [DllImport("user32")] static extern bool EnumWindows(E e,IntPtr p);
  public static string[] Owned(int pid){var items=new System.Collections.Generic.List<string>();EnumWindows((w,p)=>{if(Owner(w)==pid&&items.Count<12){var r=Bounds(w);var title=Title(w);if(title.Length>200)title=title.Substring(0,200);items.Add(title+" visible="+IsWindowVisible(w)+" rect="+r.L+","+r.T+","+r.Rt+","+r.B);}return true;},IntPtr.Zero);return items.ToArray();}
  [DllImport("user32")] static extern short GetAsyncKeyState(int v);
  [DllImport("user32")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32",EntryPoint="SystemParametersInfoW",ExactSpelling=true)] static extern bool SPI(uint a,uint b,ref int c,uint d);
  [StructLayout(LayoutKind.Sequential)] struct HC { public uint Size,Flags; public IntPtr Scheme; }
  [DllImport("user32",EntryPoint="SystemParametersInfoW",ExactSpelling=true)] static extern bool SPIHC(uint a,uint b,ref HC c,uint d);
  [DllImport("kernel32")] static extern bool GetSystemTimes(out ulong idle,out ulong kernel,out ulong user);
  [StructLayout(LayoutKind.Sequential)] struct MEM { public uint Length,Load; public ulong Total,Available,PageTotal,PageAvail,VirtualTotal,VirtualAvail,Extended; }
  [DllImport("kernel32")] static extern bool GlobalMemoryStatusEx(ref MEM m);
  public static bool KeysClear(){foreach(int k in new int[]{1,2,4,5,6,0x10,0x11,0x12})if((GetAsyncKeyState(k)&0x8000)!=0)return false;return true;}
  public static IntPtr Foreground(){return GetForegroundWindow();}
  [DllImport("user32",EntryPoint="SendMessageTimeoutW",ExactSpelling=true,SetLastError=true)] static extern IntPtr SendTimeout(IntPtr h,uint m,IntPtr w,IntPtr l,uint flags,uint timeout,out UIntPtr result);
  [StructLayout(LayoutKind.Sequential)] struct POWER { public byte AC,BatteryFlag,BatteryPercent,Saver; public uint Life,FullLife; }
  [DllImport("kernel32")] static extern bool GetSystemPowerStatus(out POWER p);
  public static bool DispatchButton(IntPtr h,uint m,int a){UIntPtr result;return SendTimeout(h,m,(IntPtr)a,IntPtr.Zero,2,200,out result)!=IntPtr.Zero;}
  [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)] struct PE {
    public uint Size,Usage,ProcessID; public UIntPtr Heap; public uint ModuleID, Threads, ParentID; public int BasePriority; public uint Flags;
    [MarshalAs(UnmanagedType.ByValTStr,SizeConst=260)] public string Exe;
  }
  [DllImport("kernel32",SetLastError=true)] static extern IntPtr CreateToolhelp32Snapshot(uint flags,uint pid);
  [DllImport("kernel32",EntryPoint="Process32FirstW",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)] static extern bool Process32FirstW(IntPtr h,ref PE entry);
  [DllImport("kernel32",EntryPoint="Process32NextW",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)] static extern bool Process32NextW(IntPtr h,ref PE entry);
  [DllImport("kernel32")] static extern bool CloseHandle(IntPtr h);
  public static int Children(int pid){
    IntPtr h=CreateToolhelp32Snapshot(2,0);if(h==new IntPtr(-1))throw new Exception("process snapshot unavailable");
    try{PE e=new PE();e.Size=(uint)Marshal.SizeOf(typeof(PE));if(!Process32FirstW(h,ref e))throw new Exception("process snapshot unreadable");int count=0;
      do{if(e.ParentID==(uint)pid)count++;}while(Process32NextW(h,ref e));if(Marshal.GetLastWin32Error()!=18)throw new Exception("process snapshot incomplete");return count;
    }finally{CloseHandle(h);}
  }
  public static int[] PowerPolicy(){POWER p;if(!GetSystemPowerStatus(out p))throw new Exception("power policy unavailable");return new int[]{p.AC,p.BatteryFlag,p.Saver};}
  public static bool Send(IntPtr h,uint m,int a){return PostMessage(h,m,(IntPtr)a,IntPtr.Zero);}
  public static int[] MotionPolicy(){int a=0;if(!SPI(0x1042,0,ref a,0))throw new Exception("animation policy unavailable");HC h=new HC();h.Size=(uint)Marshal.SizeOf(typeof(HC));if(!SPIHC(0x42,h.Size,ref h,0))throw new Exception("high contrast unavailable");return new int[]{a==0?0:1,(h.Flags&1)!=0?1:0};}
  public static ulong[] Ambient(){ulong a,b,c;if(!GetSystemTimes(out a,out b,out c))throw new Exception("system times unavailable");MEM m=new MEM();m.Length=(uint)Marshal.SizeOf(typeof(MEM));if(!GlobalMemoryStatusEx(ref m))throw new Exception("system memory unavailable");return new ulong[]{a,b,c,m.Total,m.Available};}
  public static IntPtr Card(int pid){IntPtr found=IntPtr.Zero;EnumWindows((w,p)=>{if(Owner(w)==pid&&Title(w).StartsWith("Pixel Duet • CPU")){found=w;return false;}return true;},IntPtr.Zero);return found;}
}

public static class OwnedExecutableIdentity {
  [StructLayout(LayoutKind.Sequential)] struct FileIdInfo {public ulong Volume,Low,High;}
  [DllImport("kernel32.dll",ExactSpelling=true,SetLastError=true)] static extern uint GetProcessId(IntPtr h);
  [DllImport("kernel32.dll",ExactSpelling=true,SetLastError=true)] static extern uint WaitForSingleObject(IntPtr h,uint ms);
  [DllImport("kernel32.dll",ExactSpelling=true,SetLastError=true)] static extern bool GetProcessTimes(IntPtr h,out ulong created,out ulong exited,out ulong kernel,out ulong user);
  [DllImport("kernel32.dll",EntryPoint="QueryFullProcessImageNameW",ExactSpelling=true,CharSet=CharSet.Unicode,SetLastError=true)] static extern bool QueryImage(IntPtr h,uint flags,StringBuilder buffer,ref uint n);
  [DllImport("kernel32.dll",EntryPoint="GetFinalPathNameByHandleW",ExactSpelling=true,CharSet=CharSet.Unicode,SetLastError=true)] static extern uint FinalPath(Microsoft.Win32.SafeHandles.SafeFileHandle h,StringBuilder buffer,uint n,uint flags);
  [DllImport("kernel32.dll",ExactSpelling=true,SetLastError=true)] static extern bool GetFileInformationByHandleEx(Microsoft.Win32.SafeHandles.SafeFileHandle h,int kind,out FileIdInfo info,uint n);
  public sealed class Proof {
    public uint PID;public string CreatedFileTime,ExpectedPath,ObservedImagePath,ExpectedFinalPath,ObservedFinalPath,ExpectedFileID,ObservedFileID,ExpectedSHA256,ObservedSHA256,Stage,Error;
    public long ExpectedBytes,ObservedBytes;public bool Passed;
  }
  static void Owner(IntPtr h,uint pid,ulong born){
    ulong c,e,k,u;
    if(pid==0||born==0||h==IntPtr.Zero||h==new IntPtr(-1)||!GetProcessTimes(h,out c,out e,out k,out u)||GetProcessId(h)!=pid||c!=born||WaitForSingleObject(h,0)!=258)throw new InvalidOperationException("held process PID/birth/lifetime mismatch");
  }
  // Only local drive Win32 paths, optionally normalized DOS prefix, not devices/UNC.
  public static string LocalPath(string raw){
    if(String.IsNullOrEmpty(raw)||raw.Length>=32768||raw.IndexOf('\0')>=0)throw new ArgumentException("bounded local image path");
    if(raw.StartsWith(@"\\?\",StringComparison.Ordinal))raw=raw.Substring(4);
    if(raw.Length<3||!((raw[0]>='A'&&raw[0]<='Z')||(raw[0]>='a'&&raw[0]<='z'))||raw[1]!=':'||raw[2]!='\\')throw new ArgumentException("not a local DOS drive path");
    if(raw.IndexOf(':',2)>=0)throw new ArgumentException("alternate stream path");
    return System.IO.Path.GetFullPath(raw);
  }
  public static bool InRoot(string full,string root){
    return full.StartsWith(root.TrimEnd('\\')+"\\",StringComparison.OrdinalIgnoreCase);
  }
  static string Query(IntPtr h){
    var b=new StringBuilder(32768);uint n=(uint)b.Capacity;
    if(!QueryImage(h,0,b,ref n)||n==0||n>=(uint)b.Capacity||b.Length!=(int)n)throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(),"QueryFullProcessImageNameW");
    return b.ToString();
  }
  static string Final(Microsoft.Win32.SafeHandles.SafeFileHandle h){
    var b=new StringBuilder(32768);uint n=FinalPath(h,b,(uint)b.Capacity,0);
    if(n==0||n>=(uint)b.Capacity||b.Length!=(int)n)throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(),"GetFinalPathNameByHandleW");
    return LocalPath(b.ToString());
  }
  static string FileId(Microsoft.Win32.SafeHandles.SafeFileHandle h){
    FileIdInfo f;
    if(Marshal.SizeOf(typeof(FileIdInfo))!=24||!GetFileInformationByHandleEx(h,18,out f,24))throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(),"FILE_ID_INFO");
    if(f.Low==0&&f.High==0)throw new InvalidOperationException("zero file identifier");
    return f.Volume.ToString("x16")+":"+f.Low.ToString("x16")+":"+f.High.ToString("x16");
  }
  static string Hash(System.IO.FileStream f,long size){
    if(f.Length!=size||size<=0||size>16*1024*1024)throw new InvalidOperationException("unexpected image size");
    using(var h=System.Security.Cryptography.SHA256.Create()){
      return BitConverter.ToString(h.ComputeHash(f)).Replace("-","").ToLowerInvariant();
    }
  }
  public static bool ValidFileID(string s){
    if(s==null||s.Length!=50||s[16]!=':'||s[33]!=':')return false;
    bool any=false;
    for(int i=0;i<s.Length;i++){
      if(i==16||i==33)continue;
      char c=s[i];
      if(!((c>='0'&&c<='9')||(c>='a'&&c<='f')))return false;
      if(i>16&&c!='0')any=true;
    }
    return any;
  }
  public static bool Matches(Proof p,string sha,long length){
    return p!=null && p.ExpectedFinalPath!=null && p.ObservedFinalPath!=null &&
      String.Equals(p.ExpectedFinalPath,p.ObservedFinalPath,StringComparison.OrdinalIgnoreCase) &&
      ValidFileID(p.ExpectedFileID) && p.ExpectedFileID==p.ObservedFileID &&
      p.ExpectedBytes==length && p.ObservedBytes==length && p.ExpectedSHA256==sha && p.ObservedSHA256==sha;
  }
  public static Proof Read(IntPtr h,uint pid,ulong born,string expected,string root,string sha,long size){
    var p=new Proof{PID=pid,CreatedFileTime=born.ToString(),ExpectedPath=expected,Stage="held-before"};
    try{
      Owner(h,pid,born);p.Stage="query-process-image";p.ObservedImagePath=Query(h);
      p.Stage="bounded-input-paths";
      var wanted=LocalPath(expected);var seen=LocalPath(p.ObservedImagePath);var input=LocalPath(root);
      if(!InRoot(wanted,input)||!InRoot(seen,input))throw new InvalidOperationException("image path outside owned input root");
      if((System.IO.File.GetAttributes(wanted)&System.IO.FileAttributes.ReparsePoint)!=0||(System.IO.File.GetAttributes(seen)&System.IO.FileAttributes.ReparsePoint)!=0)throw new InvalidOperationException("image reparse leaf");
      p.Stage="readonly-file-handles";
      using(var a=new System.IO.FileStream(wanted,System.IO.FileMode.Open,System.IO.FileAccess.Read,System.IO.FileShare.Read))
      using(var b=new System.IO.FileStream(seen,System.IO.FileMode.Open,System.IO.FileAccess.Read,System.IO.FileShare.Read)){
        p.ExpectedFinalPath=Final(a.SafeFileHandle);p.ObservedFinalPath=Final(b.SafeFileHandle);
        p.ExpectedFileID=FileId(a.SafeFileHandle);p.ObservedFileID=FileId(b.SafeFileHandle);
        p.ExpectedBytes=a.Length;p.ObservedBytes=b.Length;
        p.Stage="exact-identity-and-digests";
        // Never read an unexpected file's contents: require same normalized final
        // file and actual volume/file ID before hashing either read-only handle.
        if(!String.Equals(p.ExpectedFinalPath,p.ObservedFinalPath,StringComparison.OrdinalIgnoreCase)||p.ExpectedFileID!=p.ObservedFileID)throw new InvalidOperationException("different actual executable file identity");
        p.ExpectedSHA256=Hash(a,size);p.ObservedSHA256=Hash(b,size);
        if(!Matches(p,sha,size))throw new InvalidOperationException("actual executable SHA/size mismatch");
        p.Stage="held-after";Owner(h,pid,born);
      }
      p.Stage="complete";p.Passed=true;
    }catch(Exception e){p.Error=e.GetType().Name+": "+e.Message;if(p.Error.Length>1024)p.Error=p.Error.Substring(0,1024);p.Passed=false;}
    return p;
  }
}
