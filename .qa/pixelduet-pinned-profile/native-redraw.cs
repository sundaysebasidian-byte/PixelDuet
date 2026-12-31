// Existing public Win32 repaint semantics on actual owned visible windows.
// Does not synthesize input, intercept product code or change OS settings.
public static class NativeRedraw {
 [System.Runtime.InteropServices.DllImport("user32.dll",SetLastError=true)]
 static extern bool RedrawWindow(System.IntPtr h,System.IntPtr rect,System.IntPtr region,uint flags);
 [System.Runtime.InteropServices.DllImport("user32.dll")]
 static extern bool GetUpdateRect(System.IntPtr h,System.IntPtr rect,bool erase);
 [System.Runtime.InteropServices.DllImport("user32.dll")]
 static extern uint GetGuiResources(System.IntPtr process,uint flags);
 public sealed class Receipt {public int Count,PendingRegions;public double WallMS;}
 static void Owner(System.IntPtr w,int pid) {
  if(w==System.IntPtr.Zero||DuetPerfNative.Owner(w)!=pid||!DuetPerfNative.IsWindowVisible(w))
   throw new System.InvalidOperationException("actual repaint window owner or visibility");
 }
 public static Receipt Paint(System.IntPtr orange,System.IntPtr cat,int pid,int count) {
  if(pid<=0||orange==cat||count!=2000)throw new System.ArgumentException("exact batch");
  Owner(orange,pid);Owner(cat,pid);
  var r=new Receipt();var clock=System.Diagnostics.Stopwatch.StartNew();
  for(int i=0;i<count;i++){
   var h=(i&1)==0?orange:cat;
   if((i&127)==0)Owner(h,pid);
   // INVALIDATE | UPDATENOW | NOERASE: the window receives needed WM_PAINT
   // before the synchronous native return. Observe outstanding update regions.
   if(!RedrawWindow(h,System.IntPtr.Zero,System.IntPtr.Zero,0x121))
    throw new System.ComponentModel.Win32Exception(System.Runtime.InteropServices.Marshal.GetLastWin32Error(),"RedrawWindow at completed "+r.Count);
   if(GetUpdateRect(h,System.IntPtr.Zero,false))r.PendingRegions++;
   r.Count++;
  }
  Owner(orange,pid);Owner(cat,pid);r.WallMS=clock.Elapsed.TotalMilliseconds;return r;
 }
 public static uint[] Resources(System.IntPtr h){return new uint[]{GetGuiResources(h,0),GetGuiResources(h,1)};}
}
