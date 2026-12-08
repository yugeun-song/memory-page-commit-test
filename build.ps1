# cmake runs build.cmake. Without cmake on PATH, a Windows host uses the cmake that Visual Studio
# installs with its C++ CMake tools, which vswhere finds; vswhere has this fixed directory on
# every system with Visual Studio 2017 or later.
$cmake = (Get-Command cmake -CommandType Application -ErrorAction SilentlyContinue |
    Select-Object -First 1).Source
$onWindows = [Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT
if (-not $cmake -and $onWindows) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (Test-Path -LiteralPath $vswhere) {
        $cmake = & $vswhere -products * -prerelease -sort -utf8 -find `
            'Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe' |
            Select-Object -First 1
    }
}
if (-not $cmake) {
    $cause = 'cmake is not on PATH'
    if ($onWindows) {
        $cause += ', and no Visual Studio has the C++ CMake tools for Windows'
    }
    [Console]::Error.WriteLine("error: $cause; install CMake")
    exit 1
}
$self = Split-Path -Leaf $PSCommandPath
if ($args -contains '') {
    [Console]::Error.WriteLine("error: unknown argument ''; see '$self -h'")
    exit 1
}
& $cmake -D "BUILD_SCRIPT=$self" -P (Join-Path $PSScriptRoot 'build.cmake') '--' @args
exit $LASTEXITCODE
