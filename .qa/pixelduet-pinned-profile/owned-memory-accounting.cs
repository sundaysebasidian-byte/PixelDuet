using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
// Source-only diagnostic. Only a held, task-owned process handle and matching PID/create-time.
// Native query rights, no process byte reads, writes, suspension, trimming or working-set mutation.
public static class OwnedMemoryAccounting {
  [StructLayout(LayoutKind.Sequential)] public struct CountersEx {
    public uint cb, PageFaultCount;
    public UIntPtr PeakWorkingSetSize, WorkingSetSize, QuotaPeakPagedPoolUsage, QuotaPagedPoolUsage,
     QuotaPeakNonPagedPoolUsage, QuotaNonPagedPoolUsage, PagefileUsage, PeakPagefileUsage, PrivateUsage;
  }
  [StructLayout(LayoutKind.Explicit, Size=48)] public struct Region64 {
    [FieldOffset(0)] public ulong BaseAddress;
    [FieldOffset(8)] public ulong AllocationBase;
    [FieldOffset(16)] public uint AllocationProtect;
    [FieldOffset(24)] public ulong RegionSize;
    [FieldOffset(32)] public uint State;
    [FieldOffset(36)] public uint Protect;
    [FieldOffset(40)] public uint Type;
  }
  [StructLayout(LayoutKind.Sequential)] public struct AddressPage {
    public UIntPtr Address, Attributes;
  }
  [StructLayout(LayoutKind.Sequential)] struct SystemInfo {
     public ushort ProcessorArchitecture, Reserved;
     public uint PageSize;
     public IntPtr MinAddress,MaxAddress;
     public UIntPtr ActiveMask;
     public uint ProcessorCount, ProcessorType, AllocationGranularity;
     public ushort ProcessorLevel, ProcessorRevision;
  }
  [DllImport("kernel32.dll",ExactSpelling=true,SetLastError=true)] static extern uint GetProcessId(IntPtr h);
  [DllImport("kernel32.dll",ExactSpelling=true,SetLastError=true)] static extern uint WaitForSingleObject(IntPtr h,uint timeout);
  [DllImport("kernel32.dll",ExactSpelling=true,SetLastError=true)] static extern bool GetProcessTimes(IntPtr h,out ulong created,out ulong exited,out ulong kernel,out ulong user);
  [DllImport("kernel32.dll",ExactSpelling=true,SetLastError=true)] static extern bool QueryProcessCycleTime(IntPtr h,out ulong cycles);
  [DllImport("kernel32.dll",ExactSpelling=true,SetLastError=true)] static extern bool K32GetProcessMemoryInfo(IntPtr h,ref CountersEx c,uint bytes);
  [DllImport("kernel32.dll",ExactSpelling=true,SetLastError=true)] static extern UIntPtr VirtualQueryEx(IntPtr h,UIntPtr address,out Region64 r,UIntPtr size);
  [DllImport("kernel32.dll",ExactSpelling=true,SetLastError=true)] static extern bool K32QueryWorkingSetEx(IntPtr h,[In,Out] AddressPage[] info,uint bytes);
  [DllImport("kernel32.dll",ExactSpelling=true)] static extern void GetNativeSystemInfo(out SystemInfo info);
  public sealed class Counter {
    public uint PID;public ulong CreatedFileTime, CPU100ns, ProcessCycles, WorkingSetBytes, PrivateCommitBytes, PeakWorkingSetBytes, PeakCommitBytes;
  }
  public static void ValidateIdentity(uint gotPid,ulong gotCreated,uint waitResult,uint expectedPid,ulong expectedCreated) {
    if(expectedPid==0||expectedCreated==0||gotPid!=expectedPid||gotCreated!=expectedCreated||waitResult!=258) throw new InvalidOperationException("owned process identity/lifetime changed");
  }
  public static Counter Snapshot(IntPtr h,uint pid,ulong created) {
    if(!Environment.Is64BitProcess||h==IntPtr.Zero||h==new IntPtr(-1)||Marshal.SizeOf(typeof(CountersEx))!=80)throw new InvalidOperationException("x64 held owner required");
    uint p=GetProcessId(h);ulong c,e,k,u;
    if(!GetProcessTimes(h,out c,out e,out k,out u))throw new Win32Exception(Marshal.GetLastWin32Error());
    ValidateIdentity(p,c,WaitForSingleObject(h,0),pid,created);
    var m=new CountersEx();m.cb=(uint)Marshal.SizeOf(typeof(CountersEx));
    if(!K32GetProcessMemoryInfo(h,ref m,m.cb))throw new Win32Exception(Marshal.GetLastWin32Error());
    ulong cycles;if(!QueryProcessCycleTime(h,out cycles))throw new Win32Exception(Marshal.GetLastWin32Error());
    if(m.cb!=80||m.WorkingSetSize.ToUInt64()==0||m.PrivateUsage.ToUInt64()==0)throw new InvalidOperationException("invalid native counters");
    if(!GetProcessTimes(h,out c,out e,out k,out u))throw new Win32Exception(Marshal.GetLastWin32Error());
    ValidateIdentity(GetProcessId(h),c,WaitForSingleObject(h,0),pid,created);
    return new Counter { PID=pid,CreatedFileTime=created,CPU100ns=checked(k+u),ProcessCycles=cycles,WorkingSetBytes=m.WorkingSetSize.ToUInt64(),PrivateCommitBytes=m.PrivateUsage.ToUInt64(),PeakWorkingSetBytes=m.PeakWorkingSetSize.ToUInt64(),PeakCommitBytes=m.PeakPagefileUsage.ToUInt64() };
  }
  public const uint Commit=0x1000,Reserve=0x2000,Free=0x10000,Private=0x20000,Mapped=0x40000,Image=0x1000000;
  public sealed class Bucket { public ulong VirtualCommit,Resident,ResidentShared,ResidentPrivate,ResidentShareable; }
  public sealed class Census {
    public Counter Before,After;
    public Bucket PrivatePages=new Bucket(),ImagePages=new Bucket(),MappedPages=new Bucket();
    public ulong ReservedVirtualBytes,FreeVirtualBytes,QueriedCommittedBytes,PageSize,RegionCount;
  }
  // Pure checked region/page decoder, exercised offline without calling Win32.
  public static ulong Next(ulong cursor, Region64 r,ulong exclusiveEnd,ulong pageSize) {
    if(pageSize==0||(pageSize&(pageSize-1))!=0||cursor%pageSize!=0||r.BaseAddress!=cursor||r.RegionSize==0||r.RegionSize%pageSize!=0||cursor>=exclusiveEnd||r.RegionSize>exclusiveEnd-cursor)
      throw new InvalidOperationException("invalid region boundary");
    if(r.State!=Commit&&r.State!=Reserve&&r.State!=Free)throw new InvalidOperationException("unknown memory state");
    if(r.State==Commit&&r.Type!=Private&&r.Type!=Mapped&&r.Type!=Image)throw new InvalidOperationException("unknown committed memory type");
    return checked(cursor+r.RegionSize);
  }
  public static void ObservePage(Bucket b,ulong attributes,ulong pageSize) {
    if(pageSize==0||(pageSize&(pageSize-1))!=0)throw new InvalidOperationException("page size");
    if((attributes&1UL)==0)return; // valid/resident only; do not interpret invalid bit layout.
    bool sharedFlag=(attributes&(1UL<<15))!=0;
    ulong shareCount=(attributes>>1)&7UL;
    // Shared is the documented shareability bit (not proof of actual sharing).
    b.Resident=checked(b.Resident+pageSize);
    if(sharedFlag)b.ResidentShareable=checked(b.ResidentShareable+pageSize);
    if(sharedFlag&&shareCount>1)b.ResidentShared=checked(b.ResidentShared+pageSize);
    if(!sharedFlag)b.ResidentPrivate=checked(b.ResidentPrivate+pageSize);
  }
  static Bucket Kind(Census x,uint kind) {
    switch(kind){case Private:return x.PrivatePages;case Mapped:return x.MappedPages;case Image:return x.ImagePages;default:throw new InvalidOperationException("unknown memory type");}
  }
  public static Census Read(IntPtr ownedHandle,uint pid,ulong created) {
    if(Marshal.SizeOf(typeof(Region64))!=48||Marshal.SizeOf(typeof(AddressPage))!=16)throw new InvalidOperationException("x64 native layout");
    Census x=new Census();x.Before=Snapshot(ownedHandle,pid,created);SystemInfo info;GetNativeSystemInfo(out info);
    ulong page=info.PageSize,at=(ulong)info.MinAddress.ToInt64(),end=checked((ulong)info.MaxAddress.ToInt64()+1UL);
    if(page<4096||page>65536||(page&(page-1))!=0||at==0||at%page!=0||end%page!=0||end<=at)throw new InvalidOperationException("invalid native user address range");
    x.PageSize=page;const ulong commitCap=512UL*1024*1024;const ulong regionCap=65536;
    while(at<end){
      Region64 r;ulong bytes=VirtualQueryEx(ownedHandle,new UIntPtr(at),out r,new UIntPtr(48)).ToUInt64();
      if(bytes!=48)throw new Win32Exception(Marshal.GetLastWin32Error());
      ulong next=Next(at,r,end,page);x.RegionCount++;if(x.RegionCount>regionCap)throw new InvalidOperationException("region count cap");
      if(r.State==Commit){
        Bucket b=Kind(x,r.Type);x.QueriedCommittedBytes=checked(x.QueriedCommittedBytes+r.RegionSize);if(x.QueriedCommittedBytes>commitCap)throw new InvalidOperationException("committed scan cap");
        b.VirtualCommit=checked(b.VirtualCommit+r.RegionSize);ulong current=at;
        while(current<next){
          int count=(int)Math.Min((next-current)/page,4096UL);var batch=new AddressPage[count];
          for(int i=0;i<count;i++)batch[i].Address=new UIntPtr(checked(current+(ulong)i*page));
          if(!K32QueryWorkingSetEx(ownedHandle,batch,checked((uint)(count*16))))throw new Win32Exception(Marshal.GetLastWin32Error());
          for(int i=0;i<count;i++){if(batch[i].Address.ToUInt64()!=current+(ulong)i*page)throw new InvalidOperationException("working set address drift");ObservePage(b,batch[i].Attributes.ToUInt64(),page);}
          current=checked(current+(ulong)count*page);
        }
      } else if(r.State==Reserve)x.ReservedVirtualBytes=checked(x.ReservedVirtualBytes+r.RegionSize);
      else x.FreeVirtualBytes=checked(x.FreeVirtualBytes+r.RegionSize);
      at=next;
    }
    x.After=Snapshot(ownedHandle,pid,created);
    if(x.After.CPU100ns<x.Before.CPU100ns||x.After.ProcessCycles<x.Before.ProcessCycles)throw new InvalidOperationException("cpu discontinuity");
    return x; // read-only, non-atomic classification; do not claim sum == process commit.
  }
}
