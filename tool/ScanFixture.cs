// Compile with the Windows .NET Framework csc. Input must be a fresh fixture directory.
using System;
using System.IO;
using System.Diagnostics;
using System.Collections.Generic;
using System.Runtime.InteropServices;

class ScanFixture {
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
    struct FindData {
        public uint attributes;
        public System.Runtime.InteropServices.ComTypes.FILETIME creation, access, write;
        public uint high, low, reserved1, reserved2;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=260)] public string name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=14)] public string alternate;
    }
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern IntPtr FindFirstFileExW(string path, int level, out FindData entry, int search, IntPtr filter, int flags);
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern bool FindNextFileW(IntPtr handle, out FindData entry);
    [DllImport("kernel32.dll")] static extern bool FindClose(IntPtr handle);
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern IntPtr CreateFileW(string path, uint access, int share, IntPtr sa, int mode, int flags, IntPtr template);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
    static readonly IntPtr Invalid = new IntPtr(-1);
    static void Walk(string dir, List<string> files) {
        FindData e;
        IntPtr h = FindFirstFileExW(dir + @"\*",1,out e,0,IntPtr.Zero,2);
        if(h==Invalid) throw new IOException("enumeration failed");
        try {
            do {
                if(e.name=="." || e.name==".." || (e.attributes & 0x441400)!=0) continue;
                string path=Path.Combine(dir,e.name);
                if((e.attributes&16)!=0) Walk(path,files); else files.Add(path);
            } while(FindNextFileW(h,out e));
            if(Marshal.GetLastWin32Error()!=18) throw new IOException("incomplete enumeration");
        } finally { FindClose(h); }
    }
    static void Main(string[] args) {
        string root=Path.GetFullPath(args[0]);
        int n=int.Parse(args[1]);
        if(Directory.Exists(root) || n<1 || n>200000) throw new IOException("Use a new fixture");
        string deep=Path.Combine(root,"project","src", string.Join("\\", new string('d',18).ToCharArray()));
        Directory.CreateDirectory(deep);
        Directory.CreateDirectory(Path.Combine(root,"flat"));
        for(int i=0;i<n;i++) {
            string dir=i%2==0 ? Path.Combine(root,"flat") : i%13==1 ? deep : Path.Combine(root,"project","group"+(i%193));
            if(i<800) Directory.CreateDirectory(dir);
            int key=i%5==0 ? 0 : i;
            byte[] bytes=new byte[32+key%4096];
            BitConverter.GetBytes(key).CopyTo(bytes,0);
            string ext=".bin";
            if(i%500==42) {
                bytes=Convert.FromBase64String("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=");
                ext=".png";
            }
            if(i==3) ext=".rs";
            if(i==7) ext=".toml";
            using(var f=new FileStream(Path.Combine(dir,"file"+i+ext),FileMode.CreateNew)) f.Write(bytes,0,bytes.Length);
        }
        var files=new List<string>();
        var clock=Stopwatch.StartNew();
        Walk(root,files);
        Console.WriteLine("FindFirstFileExW count={0} ms={1:F2} files/s={2:F0}",files.Count,clock.Elapsed.TotalMilliseconds,files.Count/clock.Elapsed.TotalSeconds);
        if(files.Count!=n) throw new IOException("unexpected count");
        foreach(uint access in new uint[]{0x80000000,0x80}) {
            clock.Restart();
            int count=0;
            foreach(string p in files) {
                IntPtr h=CreateFileW(p,access,7,IntPtr.Zero,3,0x300000,IntPtr.Zero);
                if(h==Invalid) throw new IOException("open failed");
                CloseHandle(h);
                count++;
                if(clock.ElapsedMilliseconds>5000) break;
            }
            Console.WriteLine("access={0:X} count={1} ms={2:F2} opens/s={3:F0}",access,count,clock.Elapsed.TotalMilliseconds,count/clock.Elapsed.TotalSeconds);
        }
    }
}
