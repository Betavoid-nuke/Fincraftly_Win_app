# tests/installer-test.ps1 - real installers against a running app that keeps coming back.
$ErrorActionPreference = 'Stop'
$dir = "$env:LOCALAPPDATA\Programs\RacLink"
$old = (Get-ChildItem old\*.exe)[0].FullName
$stock = (Get-ChildItem stock\*.exe)[0].FullName
$fixed = (Get-ChildItem release -Recurse -Filter RacLink-Setup-1.4.10.exe)[0].FullName
$want = (Get-Content unpacked\resources\fincodes\VERSION).Trim()
New-Item shots -ItemType Directory -Force | Out-Null
$script:failed = 0
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @"
using System; using System.Text; using System.Collections.Generic; using System.Runtime.InteropServices;
public static class W {
  delegate bool CB(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(CB c, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr p, CB c, IntPtr l);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern IntPtr GetDlgItem(IntPtr h, int id);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  public static string Text(IntPtr h){ var s=new StringBuilder(600); GetWindowText(h,s,600); return s.ToString(); }
  public static List<IntPtr> Setup(){ var r=new List<IntPtr>(); EnumWindows((h,l)=>{ if(IsWindowVisible(h)&&Text(h).StartsWith("RacLink Setup")) r.Add(h); return true;}, IntPtr.Zero); return r; }
  public static string All(IntPtr h){ var s=new StringBuilder(); EnumChildWindows(h,(c,l)=>{ s.Append(Text(c)).Append(" | "); return true;}, IntPtr.Zero); return s.ToString(); }
  public static bool Has(IntPtr h,int id){ return GetDlgItem(h,id)!=IntPtr.Zero; }
}
"@
function Shot($name) {
  $b = [Windows.Forms.SystemInformation]::VirtualScreen
  $i = New-Object Drawing.Bitmap $b.Width, $b.Height
  [Drawing.Graphics]::FromImage($i).CopyFromScreen(0, 0, 0, 0, $i.Size); $i.Save("$PWD\shots\$name.png")
}
function Procs { @(Get-CimInstance Win32_Process | Where-Object { $_.ExecutablePath -and $_.ExecutablePath.StartsWith("$dir\", 'OrdinalIgnoreCase') }) }
function Daemon { @(Procs | Where-Object { $_.CommandLine -match 'daemon"? run' }).Count -gt 0 }
function Locked { try { [IO.File]::Move("$dir\debug.log", "$dir\debug2.log"); [IO.File]::Move("$dir\debug2.log", "$dir\debug.log"); $false } catch { $true } }
function Ver { try { (Get-Content "$dir\resources\fincodes\VERSION").Trim() } catch { 'none' } }
function Stop-Respawner { Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -match 'respawn\.ps1' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } }
function Start-Respawner {
  # What the FinCodes editor extension does, only more impatient: no FinCodes -> start it.
  # Started from VS Code, FinCodes inherits VS Code's crash-reporter pipe name; it cannot open that
  # pipe, says so in debug.log INSIDE the install folder, and keeps the file locked while it runs.
  $code = @"
`$env:CHROME_CRASHPAD_PIPE_NAME = '\\.\pipe\crashpad_1234_ABCDEFGHIJKLMNOP'
while (`$true) {
  if (-not (Get-CimInstance Win32_Process | Where-Object { `$_.Name -eq 'RacLink.exe' -and `$_.CommandLine -match 'daemon' })) {
    Add-Content '$PWD\respawns.txt' (Get-Date -Format o)
    Start-Process cmd.exe -ArgumentList '/d','/c','"$dir\resources\fincodes\bin\fincodes.cmd"','daemon','start' -WindowStyle Hidden
  }
  Start-Sleep -Milliseconds 700
}
"@
  Set-Content respawn.ps1 $code; Set-Content respawns.txt ''
  # As a normal user: FinCodes refuses to run as administrator, which this test machine is.
  $shell = (Get-Command pwsh).Source
  Set-Content respawn.cmd "@`"$shell`" -NoProfile -File `"$PWD\respawn.ps1`""
  runas /trustlevel:0x20000 "cmd.exe /d /c $PWD\respawn.cmd" | Out-Null
  for ($i = 0; $i -lt 40 -and -not (Daemon); $i++) { Start-Sleep 1 }
  if (-not (Daemon)) { throw 'FinCodes did not start' }
  Start-Sleep 3
}
function Reset {
  Stop-Respawner; Procs | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; Start-Sleep 1
  if (Test-Path $dir) { $u = "$dir\Uninstall RacLink.exe"; if (Test-Path $u) { Start-Process $u '/S' -Wait; Start-Sleep 4 }; Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue }
  $p = Start-Process $old '/S' -PassThru -Wait
  if (-not (Test-Path "$dir\RacLink.exe")) { throw "old version did not install ($($p.ExitCode))" }
}
function Run($exe, $arguments, $seconds) {
  $t = [Diagnostics.Stopwatch]::StartNew()
  $p = Start-Process $exe $arguments -PassThru; $null = $p.Handle
  if (-not $p.WaitForExit($seconds * 1000)) { Shot "timeout-$([IO.Path]::GetFileName($exe))"; Stop-Process -Id $p.Id -Force; return "TIMEOUT after ${seconds}s" }
  "exit $($p.ExitCode) in $([int]$t.Elapsed.TotalSeconds)s"
}
function Check($name, $ok, $detail) { if (-not $ok) { $script:failed++ }; Write-Host ("{0}  {1}  [{2}]" -f $(if ($ok) { 'PASS' } else { 'FAIL' }), $name, $detail) }
function Spawns { @(Get-Content respawns.txt | Where-Object { $_ }).Count }

$count = powershell -NoProfile -Command '$one = Get-CimInstance Win32_Process -Filter "ProcessId=4"; "[" + $one.Count + "] " + ($one.Count -gt 0)'
Write-Host "INFO  Windows PowerShell, .Count of ONE process: $count"


function State($n) { Write-Host "-- $n"; Procs | ForEach-Object { Write-Host "   PROC $($_.ProcessId) $($_.CommandLine)" }; if (Test-Path $dir) { Get-ChildItem $dir -File | ForEach-Object { Write-Host "   $($_.Name)" } } else { Write-Host '   no folder' } }
Reset; Start-Respawner; Stop-Respawner; State 'before'; Write-Host "locked $(Locked) TEMP=$env:TEMP dir=$dir"
$x = powershell -NoProfile -C "`$d='$dir'; `$f = Get-CimInstance -ClassName Win32_Process | ? {`$_.Path -and `$_.Path.StartsWith(`$d, 'CurrentCultureIgnoreCase')}; `$f.GetType().FullName; '[' + `$f.Count + ']'; (`$f.Count -gt 0)"; Write-Host "FIND 64: $x"
$x = & "$env:WINDIR\SysWOW64\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -C "`$d='$dir'; `$f = Get-CimInstance -ClassName Win32_Process | ? {`$_.Path -and `$_.Path.StartsWith(`$d, 'CurrentCultureIgnoreCase')}; '[' + `$f.Count + ']'; (`$f.Count -gt 0)"; Write-Host "FIND 32: $x"
Copy-Item "$dir\Uninstall RacLink.exe" "$env:TEMP\old-un.exe"
$p = Start-Process "$env:TEMP\old-un.exe" "/S /KEEP_APP_DATA /currentuser --updated _?=$dir" -PassThru -Wait; Write-Host "OLD UNINSTALLER exit $($p.ExitCode)"; State 'after uninstaller'
Reset; Start-Respawner; Stop-Respawner
$p = Start-Process $stock '/S' -PassThru; $null = $p.Handle
while (-not $p.HasExited) { $q = Get-CimInstance Win32_Process | Where-Object { $_.Name -match 'uninst|taskkill|powershell|RacLink|cmd' }; foreach ($z in $q) { $l = "$($z.ProcessId) $($z.Name) $($z.CommandLine)"; if (-not $seenp) { $seenp = @{} }; if (-not $seenp[$l]) { $seenp[$l] = 1; Write-Host "$(Get-Date -Format HH:mm:ss.f) $($l.Substring(0, [Math]::Min(230, $l.Length)))" } }; Start-Sleep -Milliseconds 100 }
Write-Host "exit $($p.ExitCode)"; State 'after 1.4.9'
