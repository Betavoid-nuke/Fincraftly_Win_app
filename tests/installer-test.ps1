# tests/installer-test.ps1 - real installers against a running app that keeps coming back.
$ErrorActionPreference = 'Stop'
Write-Host "INFO  shell $($PSVersionTable.PSVersion), process policy $(Get-ExecutionPolicy -Scope Process)"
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
  $log = $script:log = "C:\Users\Public\respawns-$([guid]::NewGuid()).txt"
  $code = @"
`$env:CHROME_CRASHPAD_PIPE_NAME = '\\.\pipe\crashpad_1234_ABCDEFGHIJKLMNOP'
while (`$true) {
  if (-not (Get-CimInstance Win32_Process | Where-Object { `$_.Name -eq 'RacLink.exe' -and `$_.CommandLine -match 'daemon' })) {
    [IO.File]::AppendAllText('$log', (Get-Date -Format o) + [Environment]::NewLine)
    Start-Process cmd.exe -ArgumentList '/d','/c','"$dir\resources\fincodes\bin\fincodes.cmd"','daemon','start' -WindowStyle Hidden
  }
  Start-Sleep -Milliseconds 700
}
"@
  Set-Content respawn.ps1 $code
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
function Spawns {   @(Get-Content $script:log -ErrorAction SilentlyContinue | Where-Object { $_ }).Count }

$one = Get-CimInstance Win32_Process -Filter 'ProcessId=4'
Write-Host "INFO  Windows PowerShell, .Count of ONE process: [$($one.Count)]"

Reset; Write-Host "INFO  old FinCodes $(Ver), new $want"
Start-Respawner; Write-Host "INFO  running before: $(@(Procs).Count), started $(Spawns)x, debug.log there $(Test-Path "$dir\debug.log"), locked $(Locked)"
$r = Run $stock '/S' 150
Check 'REPRODUCED: published 1.4.9 gets stuck when VS Code restarts FinCodes' ((Ver) -ne $want) "$r, FinCodes still $(Ver)"

# The second try on the PC: one FinCodes left from VS Code, nothing restarting it any more.
Reset; Start-Respawner; Stop-Respawner; $b = @(Procs).Count
$r = Run $stock '/S' 150
Check 'REPRODUCED: 1.4.9 stuck on the second try, one FinCodes left' ((Ver) -ne $want) "$b running before, $r, FinCodes $(Ver)"
$r = Run $fixed '/S' 150
Check 'the fixed installer straight after that failure' ($r -like 'exit 0*' -and (Ver) -eq $want) "$r, FinCodes $(Ver)"

foreach ($round in 1..4) {
  Reset; Start-Respawner
  $m = Spawns; $r = Run $fixed '/S' 150; $n = (Spawns) - $m
  Check "update while FinCodes keeps coming back (silent), round $round" ($r -like 'exit 0*' -and (Ver) -eq $want) "$r, FinCodes $(Ver), restart attempts $n"
}
for ($i = 0; $i -lt 30 -and -not (Daemon); $i++) { Start-Sleep 1 }; Check 'new FinCodes starts again afterwards' (Daemon) "$(@(Procs).Count) running"

Reset; Start-Process "$dir\RacLink.exe"; Start-Sleep 20; $b = @(Procs).Count
$r = Run $fixed '/S' 150
Check 'update while the app window is open (silent)' ($b -gt 0 -and $r -like 'exit 0*' -and (Ver) -eq $want) "$b processes before, $r, FinCodes $(Ver)"

Reset
$r = Run $fixed '/S' 150
Check 'update while nothing runs' ($r -like 'exit 0*' -and (Ver) -eq $want) $r
$r = Run $fixed '/S --updated' 150
Check 'same version again, as the auto-updater does it' ($r -like 'exit 0*' -and (Ver) -eq $want) $r

# With windows, as a person does it: Install, OK to close the app, then the Done screen.
Reset; Start-Process "$dir\RacLink.exe"; Start-Sleep 15; Start-Respawner; Start-Sleep 5
$p = Start-Process $fixed -PassThru; $clock = [Diagnostics.Stopwatch]::StartNew(); $asked = 0; $stuck = 0; $clicked = $false; $seen = @{}
while (-not $p.HasExited -and $clock.Elapsed.TotalSeconds -lt 150) {
  Start-Sleep -Milliseconds 500
  foreach ($h in [W]::Setup()) {
    $t = [W]::All($h)
    if ($t -match 'Click OK to close it') { $asked++; Shot 'gui-asked'; [void][W]::PostMessage($h, 0x111, [IntPtr]1, [IntPtr]0); Start-Sleep 1 }
    elseif ($t -match 'cannot be closed|could not close') { $stuck++; Shot 'gui-stuck'; Stop-Process -Id $p.Id -Force }
    elseif (-not $clicked) { Start-Sleep 1; Shot 'gui-welcome'; [void][W]::PostMessage($h, 0x111, [IntPtr]1, [IntPtr]0); $clicked = $true }
    elseif ((Ver) -eq $want -and (Test-Path "$dir\Uninstall RacLink.exe") -and -not $seen.done) { Start-Sleep 6; Shot 'gui-done'; $seen.done = [int]$clock.Elapsed.TotalSeconds; Stop-Process -Id $p.Id -Force }
  }
}
Shot 'gui-end'
Check 'update by hand with the app open and FinCodes coming back' ($asked -eq 1 -and $stuck -eq 0 -and $seen.done -and (Ver) -eq $want) "asked $asked, stuck $stuck, done screen after $($seen.done)s, FinCodes $(Ver)"

# A PC where PowerShell cannot run.
Reset; Start-Process "$dir\RacLink.exe"; Start-Sleep 15; Start-Respawner; Start-Sleep 4
$k = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\powershell.exe'
New-Item $k -Force | Out-Null; Set-ItemProperty $k Debugger 'C:\does-not-exist.exe'
$r = Run $fixed '/S' 150
Remove-Item $k -Force
Check 'update where PowerShell is blocked' ($r -like 'exit 0*' -and (Ver) -eq $want) "$r, FinCodes $(Ver)"

# Uninstall while it keeps coming back.
Start-Sleep 8; Start-Process "$dir\Uninstall RacLink.exe" '/S' -Wait; Start-Sleep 15; Stop-Respawner
Check 'uninstall while FinCodes keeps coming back' (-not (Test-Path "$dir\RacLink.exe")) "folder left: $(Test-Path $dir)"

foreach ($n in 'gui-welcome', 'gui-asked', 'gui-done') {
  $f = "$PWD\shots\$n.png"; if (Test-Path $f) {
    $i = [Drawing.Image]::FromFile($f); $m = New-Object IO.MemoryStream; $i.Save($m, [Drawing.Imaging.ImageFormat]::Jpeg)
    Write-Host "SHOT $n $([Convert]::ToBase64String($m.ToArray()))" } }
if ($script:failed) { Write-Host "$script:failed FAILED"; exit 1 }; Write-Host 'ALL PASSED'
