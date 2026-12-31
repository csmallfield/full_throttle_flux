# Launch Plant Factory with a script, close the Welcome dialog when it appears, wait for exit.
param([Parameter(Mandatory=$true)][string]$Script, [int]$TimeoutSec = 1500)
Add-Type @"
using System; using System.Text; using System.Runtime.InteropServices; using System.Collections.Generic;
public class PFW { public delegate bool EP(IntPtr h, IntPtr l);
[DllImport("user32.dll")] public static extern bool EnumWindows(EP f, IntPtr l);
[DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
public static List<KeyValuePair<IntPtr,string>> List(uint pid){ var r=new List<KeyValuePair<IntPtr,string>>(); EnumWindows((h,l)=>{uint p; GetWindowThreadProcessId(h,out p); if(p==pid && IsWindowVisible(h)){var sb=new StringBuilder(512); GetWindowText(h,sb,512); r.Add(new KeyValuePair<IntPtr,string>(h,sb.ToString()));} return true;},IntPtr.Zero); return r;} }
"@
$cd = "$env:APPDATA\e-on software\PlantFactory\Config\Crash.detect"
$pr = Start-Process -FilePath 'D:\05_eon\plantFactory\Application\PlantFactory.exe' -ArgumentList '--python', "`"$Script`"", '--' -WorkingDirectory 'D:\05_eon\plantFactory\Application' -PassThru
"started pid $($pr.Id)"
$closed = $false; $t0 = Get-Date
while (-not $pr.HasExited -and ((Get-Date) - $t0).TotalSeconds -lt $TimeoutSec) {
    foreach ($kv in [PFW]::List([uint32]$pr.Id)) {
        if ($kv.Value -eq 'Welcome!') { [PFW]::PostMessage($kv.Key, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null; if (-not $closed) { "closed Welcome" }; $closed = $true }
        elseif ($kv.Value -eq 'Error') { "ERROR dialog seen"; }
    }
    Start-Sleep -Milliseconds 1500; $pr.Refresh()
}
if ($pr.HasExited) { "exited code $($pr.ExitCode) after $([int]((Get-Date)-$t0).TotalSeconds)s" } else { "TIMEOUT, still running"; [PFW]::List([uint32]$pr.Id) | ForEach-Object { "  window '$($_.Value)'" } }
