$ErrorActionPreference = 'Stop'
$cdb = "${env:ProgramFiles(x86)}\Windows Kits\10\Debuggers\x64\cdb.exe"
Write-Host "CDB available: $(Test-Path $cdb)"
$tail = [Collections.Generic.Queue[string]]::new()
$observed = $false
$completed = $false
flutter test --no-pub -r expanded test/native/c/sentry_native_test.dart --plain-name 'rapid Windows init and close' 2>&1 |
    ForEach-Object {
        $line = "$_"
        $tail.Enqueue($line)
        if ($tail.Count -gt 35) { [void]$tail.Dequeue() }
        if ($line -notmatch 'Shell: \[sentry\]') { Write-Host $line }
        if ($line.Contains("Completed $env:SENTRY_CYCLES cycles")) { $completed = $true }
        if (!$observed -and $line -match 'Slow close at cycle (\d+).*pid=(\d+)') {
            $observed = $true
            $tester = [int]$Matches[2]
            $tail | ForEach-Object { Write-Host $_ }
            if ((Get-Process -Id $tester).ProcessName -ne 'flutter_tester') {
                throw 'Expected a flutter_tester process'
            }
            if (Test-Path $cdb) {
                # Noninvasive attach. Only print symbols, thread IDs and lock state.
                $commands = '.symfix; .reload /f ntdll.dll; .reload /f sentry.dll; lmvm sentry; dd sentry!diagnostic_handler_tid L1; !critsec ntdll!LdrpLoaderLock; ~* kn 20; q'
                & $cdb -pv -p $tester -c $commands 2>&1 | ForEach-Object { Write-Host "$_" }
            }
        }
    }
$result = $LASTEXITCODE
$project = Get-ChildItem temp/native-test-breakpad/build -Filter breakpad_client.vcxproj -Recurse | Select-Object -First 1
if (!$project) { throw 'Breakpad project missing' }
$cooperative = Select-String -Quiet -SimpleMatch -Path $project.FullName -Pattern BREAKPAD_NO_TERMINATE_THREAD
Write-Host "Compiled with cooperative shutdown: $cooperative"
if ($cooperative -ne ($env:SENTRY_4361 -eq 'cooperative')) { throw 'Unexpected Breakpad flags' }
if ($observed -or !$completed -or $result -ne 0) {
    $tail | ForEach-Object { Write-Host $_ }
    throw "Stress run incomplete (flutter exit $result, slow close $observed)"
}
