$python = (Get-Command python, python3 -CommandType Application -ErrorAction SilentlyContinue |
    Select-Object -First 1).Source
if (-not $python) {
    [Console]::Error.WriteLine('error: python is not on PATH; install Python 3')
    exit 1
}
& $python (Join-Path $PSScriptRoot 'scripts/build_debug.py') @args
exit $LASTEXITCODE
