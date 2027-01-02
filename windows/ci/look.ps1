# Runs Veylit on this machine: takes its pictures, then measures it doing nothing.
$ErrorActionPreference = 'Stop'
$exe = Resolve-Path 'target/release/Veylit.exe'
$out = New-Item -ItemType Directory -Force 'out'
Copy-Item $exe $out
"exe size: {0:N0} KB" -f ((Get-Item $exe).Length / 1KB) | Tee-Object "$out/numbers.txt"

$shotProfile = "$out/profile-shot"
$p = Start-Process $exe -ArgumentList '--shot', "$out", '--profile', "$shotProfile" -PassThru
if (-not $p.WaitForExit(90000)) { $p.Kill(); $failed = 'The picture run did not finish' }
elseif ($p.ExitCode -ne 0) { $failed = "The picture run ended with code $($p.ExitCode)" }
Copy-Item "$shotProfile/veylit.log" "$out/shot.log" -ErrorAction SilentlyContinue
Get-Content "$out/shot.log" -ErrorAction SilentlyContinue

# The same walk with a plain window, to compare the blur.
$p = Start-Process $exe -ArgumentList '--shot', "$out/plain", '--profile', "$shotProfile-plain", '--plain' -PassThru
if (-not $p.WaitForExit(60000)) { $p.Kill() }

# Idle: start as a person would, leave it alone, and see what it uses.
$idleProfile = "$out/profile-idle"
$p = Start-Process $exe -ArgumentList '--profile', "$idleProfile" -PassThru
Start-Sleep 10
$p.Refresh()
if ($p.HasExited) { $failed = 'Veylit closed by itself' } else {
  $before = $p.TotalProcessorTime.TotalMilliseconds
  Start-Sleep 20
  $p.Refresh()
  $used = $p.TotalProcessorTime.TotalMilliseconds - $before
  @(
    "idle cpu: {0:N1} ms in 20 s ({1:N3}% of one core)" -f $used, ($used / 200)
    "working set: {0:N1} MB" -f ($p.WorkingSet64 / 1MB)
    "private memory: {0:N1} MB" -f ($p.PrivateMemorySize64 / 1MB)
    "threads: $($p.Threads.Count), handles: $($p.HandleCount)"
  ) | Tee-Object "$out/numbers.txt" -Append
  $p.Kill()
}
Copy-Item "$idleProfile/veylit.log" "$out/idle.log" -ErrorAction SilentlyContinue
Remove-Item -Recurse -Force $shotProfile, "$shotProfile-plain", $idleProfile -ErrorAction SilentlyContinue
if ($failed) { Write-Error $failed }
