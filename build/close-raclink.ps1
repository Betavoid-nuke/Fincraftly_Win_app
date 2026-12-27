# =============================================================================
# build/close-raclink.ps1 - closes everything that runs from the RacLink folder
# -----------------------------------------------------------------------------
# Run by the installer and the uninstaller (build/installer.nsh, macro
# customCheckAppRunning). Replaces electron-builder's own check, which could not
# see a SINGLE leftover process ((...).Count is empty for one CIM object in
# Windows PowerShell 5.1) and so went on to replace files FinCodes still held.
#
# In (environment): RACLINK_DIR install folder, RACLINK_EXE program file name,
#   RACLINK_SELF the (un)installer's own process id, RACLINK_MODE check | close,
#   RACLINK_GRACE ms to let the app leave by itself first (auto-update),
#   RACLINK_LIMIT ms to keep trying (1 = close once and return).
# Exit code: 0 nothing runs, 1 something still runs, 3 processes cannot be read.
# Keep this file plain ASCII: Windows PowerShell 5.1 reads it without a BOM.
# =============================================================================
$folder = $env:RACLINK_DIR.TrimEnd('\') + '\'
$self = [int]$env:RACLINK_SELF
$session = (Get-Process -Id $PID).SessionId

function Find-RacLink {
  try { $all = @(Get-CimInstance -ClassName Win32_Process -ErrorAction Stop) } catch { exit 3 }
  foreach ($process in $all) {
    if ($process.ProcessId -eq $self -or $process.ProcessId -eq $PID) { continue }
    if ($process.ExecutablePath) {
      if ($process.ExecutablePath.StartsWith($folder, [StringComparison]::OrdinalIgnoreCase)) { $process }
    } elseif ($process.Name -ieq $env:RACLINK_EXE -and $process.SessionId -eq $session) {
      $process   # Windows hides the path of a program running as administrator
    }
  }
}

if ($env:RACLINK_MODE -eq 'check') { if (@(Find-RacLink).Count -gt 0) { exit 1 } else { exit 0 } }

$clock = [Diagnostics.Stopwatch]::StartNew()
while ($clock.ElapsedMilliseconds -lt [int]$env:RACLINK_GRACE -and @(Find-RacLink).Count -gt 0) { Start-Sleep -Milliseconds 300 }

# Gone means gone twice in a row: something may be starting it again.
$clock.Restart()
$clean = 0
do {
  $running = @(Find-RacLink)
  if ($running.Count -eq 0) {
    $clean++
    if ($clean -ge 2) { exit 0 }
  } else {
    $clean = 0
    foreach ($process in $running) { Stop-Process -Id $process.ProcessId -Force -ErrorAction SilentlyContinue }
  }
  if ([int]$env:RACLINK_LIMIT -gt 1) { Start-Sleep -Milliseconds 400 }
} while ($clock.ElapsedMilliseconds -lt [int]$env:RACLINK_LIMIT)
exit 1
