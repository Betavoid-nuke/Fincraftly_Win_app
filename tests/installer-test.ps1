$dir = "$env:LOCALAPPDATA\Programs\RacLink"
foreach ($exe in (Get-ChildItem old\*.exe)[0].FullName, (Get-ChildItem stock\*.exe)[0].FullName) {
  Start-Process $exe '/S' -Wait; Write-Host "== $exe"
  foreach ($pipe in '\\.\pipe\crashpad_1234_ABCDEFGHIJKLMNOP', '') {
    Remove-Item "$dir\debug.log" -ErrorAction SilentlyContinue
    if ($pipe) { $env:CHROME_CRASHPAD_PIPE_NAME = $pipe } else { Remove-Item Env:CHROME_CRASHPAD_PIPE_NAME -ErrorAction SilentlyContinue }
    $out = cmd /d /c "$dir\resources\fincodes\bin\fincodes.cmd" daemon start 2>&1; Write-Host "OUT $out"
    Start-Sleep 6
    Get-CimInstance Win32_Process -Filter "Name='RacLink.exe'" | ForEach-Object { Write-Host "PROC $($_.ProcessId) $($_.CommandLine)" }
    Write-Host "pipe=[$pipe] debug.log=$(Test-Path "$dir\debug.log")"
    if (Test-Path "$dir\debug.log") { Get-Content "$dir\debug.log" | Write-Host; try { [IO.File]::Move("$dir\debug.log", "$dir\debug2.log"); Write-Host 'MOVE ok' } catch { Write-Host "MOVE $_" } }
    Get-Process RacLink -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 1
  }
}
Get-ChildItem $env:USERPROFILE\.fincodes\logs | ForEach-Object { Write-Host "LOG $($_.Name)"; Get-Content $_.FullName -Tail 6 | Write-Host }
