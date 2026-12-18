param([Parameter(Mandatory)][string]$Serial)

$ErrorActionPreference='Stop'
if ($Serial -notmatch '^emulator-[0-9]+$' -or (adb.exe -s $Serial shell getprop ro.kernel.qemu) -ne '1') {
    throw 'Use a disposable Android 13 emulator.'
}
$pkg='com.persistsoft.pingstow'
$fixture="$pkg.test/com.persistsoft.pingstow.FixtureReceiver"
$runner="$pkg.test/com.persistsoft.pingstow.ArchiveChecks"
function Send-ArchiveFixture([string]$Scenario) {
    adb.exe -s $Serial shell am broadcast --include-stopped-packages -n $fixture -a com.persistsoft.pingstow.TEST --es scenario $Scenario
    if ($LASTEXITCODE -ne 0) { throw 'Fixture broadcast failed' }
}

# Run after upgrading the seeded 0.1.2 emulator. Instrumentation ends the target process.
adb.exe -s $Serial shell am start -W -n "$pkg/.MainActivity"
Start-Sleep 5
adb.exe -s $Serial shell input keyevent KEYCODE_HOME
Send-ArchiveFixture 'QuickTest'
Start-Sleep 3
$deep=(adb.exe -s $Serial shell dumpsys deviceidle enabled deep).Trim()
try {
    if($deep -eq "0"){adb.exe -s $Serial shell dumpsys deviceidle enable deep}
    adb.exe -s $Serial shell input keyevent KEYCODE_SLEEP
    adb.exe -s $Serial shell dumpsys battery unplug
    adb.exe -s $Serial shell dumpsys deviceidle force-idle deep
    Start-Sleep 3
    $before=adb.exe -s $Serial shell dumpsys deviceidle get deep
    if ($before.Trim() -ne 'IDLE') { throw "Unable to enter idle: $before" }
    Send-ArchiveFixture 'SleepTest'
    Start-Sleep 4
    $after=adb.exe -s $Serial shell dumpsys deviceidle get deep
    "Idle state after notification: $after"
} finally {
    adb.exe -s $Serial shell dumpsys deviceidle unforce
    if($deep -eq "0"){adb.exe -s $Serial shell dumpsys deviceidle disable deep}
    adb.exe -s $Serial shell dumpsys battery reset
    adb.exe -s $Serial shell input keyevent KEYCODE_WAKEUP
    adb.exe -s $Serial shell wm dismiss-keyguard
}
adb.exe -s $Serial shell am instrument -w -e case verify $runner


