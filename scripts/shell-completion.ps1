$projectBuildRoot = (Get-Item -LiteralPath (Join-Path $PSScriptRoot '..')).FullName
if (-not (Test-Path variable:global:ProjectBuildCompletionRoots)) {
    $global:ProjectBuildCompletionRoots = [System.Collections.Generic.HashSet[string]]::new(
        [System.StringComparer]::OrdinalIgnoreCase
    )
}
$null = $global:ProjectBuildCompletionRoots.Add($projectBuildRoot)
Remove-Variable projectBuildRoot

Register-ArgumentCompleter -Native -CommandName 'build.ps1', './build.ps1', '.\build.ps1' -ScriptBlock {
    param($wordToComplete, $commandAst)

    $name = $commandAst.GetCommandName()
    if (-not $name) {
        return
    }
    $command = Get-Command -Name $name -CommandType ExternalScript -ErrorAction SilentlyContinue
    if (-not $command -or -not $global:ProjectBuildCompletionRoots.Contains((Split-Path -Parent $command.Path))) {
        return
    }

    $prefix = $wordToComplete.Trim("'").Trim('"')
    $query = @('--completion-list')
    if ($prefix) {
        $query += $prefix
    }
    & $command.Path @query 2>$null | ForEach-Object {
        [System.Management.Automation.CompletionResult]::new($_)
    }
}

Register-ArgumentCompleter -Native -CommandName 'debug.ps1', './debug.ps1', '.\debug.ps1',
    'build-debug.ps1', './build-debug.ps1', '.\build-debug.ps1' -ScriptBlock {
    param($wordToComplete, $commandAst)

    $name = $commandAst.GetCommandName()
    if (-not $name) {
        return
    }
    $command = Get-Command -Name $name -CommandType ExternalScript -ErrorAction SilentlyContinue
    if (-not $command -or -not $global:ProjectBuildCompletionRoots.Contains((Split-Path -Parent $command.Path))) {
        return
    }

    $prefix = $wordToComplete.Trim("'").Trim('"')
    if (-not $prefix.StartsWith('-')) {
        return
    }
    $flags = @(
        '--qemu-user', '--sysroot', '--cpu', '--debugger', '--connect', '--socket',
        '--wsl', '--wsl-distro', '--wsl-dir', '--help'
    )
    if ((Split-Path -Leaf $command.Path) -eq 'build-debug.ps1') {
        $flags += '--profile'
    } else {
        $flags += '--preset'
    }
    $flags | Where-Object { $_.StartsWith($prefix) } | ForEach-Object {
        [System.Management.Automation.CompletionResult]::new($_)
    }
}
