# Orchestrates one verification run: MATLAB checks in one session plus
# non-MATLAB checks (tools/checks/<name>.ps1), baselines, logs, exit code.
#   -Quiet   agent mode: only issue lines (through summarize.ps1), then summary
#   -Update  ratchet baselines down (never adds entries)
#   -PrintMatlabCall  selftest: print the MATLAB -batch command and exit 0
# Exit 0 (PASS) only when every check ran and none failed.
# Exit 2 (partial) when any check did not run and none failed.
# Exit 1 (FAIL) when a check errors or reports an issue. A not-run check
# does not hide that failure.
param(
    [string]$MatlabChecks = 'parse lint compat complexity deps tests types naming',
    [string]$ExternalChecks = 'style',
    [string[]]$Target = @(),
    [switch]$Quiet,
    [switch]$Update,
    [string]$Matlab = 'C:\Program Files\MATLAB\R2026b\bin\matlab.exe',
    [int]$KeepReports = 10,
    [Parameter(DontShow)]
    [switch]$PrintMatlabCall
)
$ErrorActionPreference = 'Stop'
# git diff --quiet exits 1 when the tree is dirty; that is an answer, not a failure.
if (Test-Path variable:PSNativeCommandUseErrorActionPreference) {
    $PSNativeCommandUseErrorActionPreference = $false
}

function Find-ConfigRoot([string]$Start) {
    $dir = [IO.Path]::GetFullPath($Start)
    while ($true) {
        if (Test-Path -LiteralPath (Join-Path $dir 'config\verify.json')) { return $dir }
        $parent = Split-Path -Parent $dir
        if (-not $parent -or $parent -eq $dir) {
            throw "No config/verify.json found at or above $Start."
        }
        $dir = $parent
    }
}

function Resolve-StartPath([string]$Start, [string]$Path) {
    if ([IO.Path]::IsPathRooted($Path)) { return [IO.Path]::GetFullPath($Path) }
    return [IO.Path]::GetFullPath((Join-Path $Start $Path))
}

function ConvertTo-RootRelative([string]$Root, [string]$Path) {
    $rel = [IO.Path]::GetRelativePath([IO.Path]::GetFullPath($Root), [IO.Path]::GetFullPath($Path))
    return ($rel -replace '\\', '/')
}

function Invoke-Git {
    param([Parameter(Mandatory = $true)][string[]]$ArgumentList)
    # Named -ArgumentList so tokens like --quiet are not bound as parameters.
    $out = & git @ArgumentList 2>&1
    $lines = @($out | ForEach-Object { "$_" } | Where-Object { $_ -ne '' })
    return [pscustomobject]@{ Exit = $LASTEXITCODE; Lines = $lines }
}

function Get-BaseRef([string]$Root) {
    $sym = Invoke-Git -ArgumentList @('-C', $Root, 'symbolic-ref', '--quiet', '--short', 'refs/remotes/origin/HEAD')
    if ($sym.Exit -eq 0 -and $sym.Lines.Count -gt 0) { return $sym.Lines[0].Trim() }
    foreach ($candidate in @('origin/main', 'origin/master', 'main', 'master')) {
        $ver = Invoke-Git -ArgumentList @('-C', $Root, 'rev-parse', '--verify', '--quiet', $candidate)
        if ($ver.Exit -eq 0) { return $candidate }
    }
    throw 'No base branch (origin/HEAD, main, or master).'
}

function Get-GitMatlabFiles([string]$Root, [string[]]$DiffArgs) {
    $top = Invoke-Git -ArgumentList @('-C', $Root, 'rev-parse', '--show-toplevel')
    if ($top.Exit -ne 0) { throw "git rev-parse failed: $($top.Lines -join ' ')" }
    $gitRoot = $top.Lines[0].Trim()
    $diff = Invoke-Git -ArgumentList (@('-C', $gitRoot) + $DiffArgs)
    if ($diff.Exit -ne 0) { throw "git diff failed ($($diff.Exit)): $($diff.Lines -join ' ')" }
    $found = [System.Collections.Generic.List[string]]::new()
    foreach ($rel in $diff.Lines) {
        $rel = ($rel.Trim() -replace '\\', '/')
        if ($rel -notmatch '\.m$') { continue }
        $abs = Join-Path $gitRoot ($rel -replace '/', [IO.Path]::DirectorySeparatorChar)
        if (-not (Test-Path -LiteralPath $abs)) { continue }
        $found.Add((ConvertTo-RootRelative $Root $abs))
    }
    return $found
}

function Get-StyleBlocker {
    $py = Get-Command python -ErrorAction SilentlyContinue
    if (-not $py) { return 'python not on PATH' }
    $probe = @(& python -c "import miss_hit_core" 2>&1 | ForEach-Object { "$_" })
    if ($LASTEXITCODE -eq 0) { return $null }
    $text = (($probe | ForEach-Object { "$_".Trim() } | Where-Object { $_ }) -join ' ').Trim()
    if ($text -match 'No module named \S+') { return "MISS_HIT not installed ($($Matches[0]))" }
    if (-not $text) { return 'MISS_HIT not installed' }
    if ($text.Length -gt 160) { $text = $text.Substring(0, 160) }
    return "MISS_HIT: $text"
}

# One MATLAB cell literal. ',' is a row (1-by-N). ';' is a column (N-by-1).
function Format-MatlabCell {
    param($Items, [string]$Separator)
    '{' + ((@($Items) | ForEach-Object { "'" + ($_ -replace "'", "''") + "'" }) -join $Separator) + '}'
}

$toolRoot = Split-Path $PSScriptRoot -Parent
$startDir = (Get-Location).Path
$root = Find-ConfigRoot $startDir
Import-Module (Join-Path $PSScriptRoot 'Baseline.psm1') -Force

# just verify passes every path as one string ('matlab sample', or two
# absolute paths joined by a space). Split that form when the whole string
# is not itself an existing path. Keep an existing path intact so a name
# with spaces is not torn into fragments. A missing path stays whole so the
# later existence check can name it.
$expandedTarget = [System.Collections.Generic.List[string]]::new()
foreach ($item in @($Target)) {
    if (-not $item) { continue }
    $asPath = Resolve-StartPath $startDir $item
    if (Test-Path -LiteralPath $asPath) {
        $expandedTarget.Add($item)
        continue
    }
    $parts = @($item -split '\s+' | Where-Object { $_ })
    $partExists = $false
    foreach ($part in $parts) {
        if (Test-Path -LiteralPath (Resolve-StartPath $startDir $part)) { $partExists = $true; break }
    }
    if ($parts.Count -gt 1 -and $partExists) {
        foreach ($part in $parts) { $expandedTarget.Add($part) }
    }
    else {
        $expandedTarget.Add($item)
    }
}
$Target = @($expandedTarget)
$matlabNames = @($MatlabChecks -split '\s+' | Where-Object { $_ })
$externalNames = @($ExternalChecks -split '\s+' | Where-Object { $_ })
$resolvedExplicit = @()
if ($Target.Count) {
    $fileKind = 'explicit paths'
    # Keep the resolved absolute paths for the existence check. GetRelativePath
    # returns an absolute path when the target is on another Windows drive or
    # UNC root, and Join-Path would then look under $root.
    $resolvedExplicit = @($Target | ForEach-Object { Resolve-StartPath $startDir $_ })
    $files = @($resolvedExplicit | ForEach-Object { ConvertTo-RootRelative $root $_ })
}
else {
    $worktree = Invoke-Git -ArgumentList @('-C', $root, 'diff', '--quiet', 'HEAD')
    if ($worktree.Exit -eq 1) {
        $fileKind = 'working tree (staged and unstaged)'
        $files = @(Get-GitMatlabFiles $root @('diff', '--name-only', '--diff-filter=ACMR', 'HEAD'))
    }
    elseif ($worktree.Exit -eq 0) {
        $base = Get-BaseRef $root
        $fileKind = "branch vs base ($base)"
        $baseCommit = Invoke-Git -ArgumentList @('-C', $root, 'merge-base', 'HEAD', $base)
        if ($baseCommit.Exit -ne 0) { throw "git merge-base failed: $($baseCommit.Lines -join ' ')" }
        $files = @(Get-GitMatlabFiles $root @('diff', '--name-only', '--diff-filter=ACMR', $baseCommit.Lines[0].Trim(), 'HEAD'))
    }
    else { throw "git diff --quiet failed ($($worktree.Exit)): $($worktree.Lines -join ' ')" }
}
Set-Location $root

# Explicit paths must exist and name MATLAB source before any check runs.
# MATLAB's expandFiles already errors on a missing path; without the
# existence check the style check reports the miss as an mh_style.py issue.
# A present non-.m file, or a folder with no .m files, makes MISS_HIT
# analyse 0 files and style report a clean run.
if ($fileKind -eq 'explicit paths') {
    for ($i = 0; $i -lt $resolvedExplicit.Count; $i++) {
        $abs = $resolvedExplicit[$i]
        $shown = $files[$i]
        if (-not (Test-Path -LiteralPath $abs)) {
            throw "Path '$shown' does not exist. Pass an existing .m file or folder."
        }
        $isMatlabFile = (Test-Path -LiteralPath $abs -PathType Leaf) -and
            $abs.EndsWith('.m', [StringComparison]::OrdinalIgnoreCase)
        $isMatlabFolder = $false
        if (Test-Path -LiteralPath $abs -PathType Container) {
            $isMatlabFolder = [bool](
                Get-ChildItem -LiteralPath $abs -Recurse -File -ErrorAction SilentlyContinue |
                    Where-Object { $_.Extension.Equals('.m', [StringComparison]::OrdinalIgnoreCase) } |
                    Select-Object -First 1
            )
        }
        if (-not ($isMatlabFile -or $isMatlabFolder)) {
            throw "Path '$shown' is not a .m file or a folder that contains .m files."
        }
    }
}

# files (:,1) is a column, so that cell is joined with ';'.
# checkNames (1,:) is a row, so that cell stays comma-separated.
$mode = if ($Update) { 'update' } else { 'check' }
$verbose = if ($Quiet) { 'false' } else { 'true' }
$fileExpr = if ($files.Count) { Format-MatlabCell -Items $files -Separator ';' } else { 'strings(0,1)' }
$matlabDir = ((Join-Path $toolRoot 'matlab') -replace '\\', '/')
$call = "addpath('$($matlabDir -replace "'", "''")'); verify.run($(Format-MatlabCell -Items $matlabNames -Separator ','), " +
        "$fileExpr, 'Mode', '$mode', 'Verbose', $verbose);"
if ($PrintMatlabCall) {
    Write-Output $call
    exit 0
}

$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmss') + 'Z'
$reportDir = Join-Path $root "reports/$stamp"
New-Item -ItemType Directory -Force $reportDir | Out-Null
$env:VERIFY_REPORT_DIR = $reportDir
$log = Join-Path $reportDir 'verify.log'
$clock = [Diagnostics.Stopwatch]::StartNew()

function Out-Line([string]$Line, [switch]$Always) {
    Add-Content -LiteralPath $log -Value $Line
    if ($Always -or -not $Quiet) { Write-Output $Line }
}

$issues = [System.Collections.Generic.List[string]]::new()
$notRun = [System.Collections.Generic.List[string]]::new()
$shown = if ($files.Count) { $files -join ' ' } else { '(none)' }
Out-Line "verify: file set: $fileKind" -Always
Out-Line "verify: files: $shown" -Always
Out-Line "verify: report $(Resolve-Path -Relative $reportDir)"

# An explicit -Matlab that is not on disk is unavailable, even if some other
# matlab is on PATH (selftest passes a missing path). Otherwise use the
# configured executable when it exists, else `matlab` on PATH.
$matlabExplicit = $PSBoundParameters.ContainsKey('Matlab')
$matlabCmd = $null
if ($Matlab -and (Test-Path -LiteralPath $Matlab)) {
    $matlabCmd = $Matlab
} elseif (-not $matlabExplicit) {
    $onPath = Get-Command matlab -ErrorAction SilentlyContinue
    if ($onPath) { $matlabCmd = $onPath.Source }
}

foreach ($name in $externalNames) {
    if (-not $files.Count) {
        # Nothing to check. With MATLAB this stays the historical skip so a
        # clean tree can still PASS. Without MATLAB every line says not-run.
        if ($matlabCmd) {
            Out-Line ('-- {0,-11} skipped (no files)' -f $name)
        } else {
            Out-Line ('-- {0,-11} not-run (no files)' -f $name) -Always
            $notRun.Add($name)
        }
        continue
    }
    if ($name -eq 'style') {
        $blocker = Get-StyleBlocker
        if ($blocker) {
            Out-Line ('-- {0,-11} not-run ({1})' -f $name, $blocker) -Always
            $notRun.Add($name)
            continue
        }
    }
    $t = [Diagnostics.Stopwatch]::StartNew()
    try {
        $found = @(& (Join-Path $PSScriptRoot "checks/$name.ps1") @files)
    } catch {
        $reason = ($_.Exception.Message -replace '\s+', ' ').Trim()
        if ($reason.Length -gt 160) { $reason = $reason.Substring(0, 160) }
        $l = "tools/checks/${name}.ps1:0:0: error: [$name/crashed] $reason"
        $issues.Add($l)
        # Same as other issue lines: quiet mode prints $issues once via summarize.ps1.
        # -Always here would show the crash twice. The not-run line stays visible.
        Out-Line $l
        Out-Line ('-- {0,-11} not-run ({1})' -f $name, $reason) -Always
        $notRun.Add($name)
        continue
    }
    $lines = @(Invoke-Baseline -Check $name -Issues $found -Root $root -Update:$Update)
    foreach ($l in $lines) { if ($l -match $IssuePattern) { $issues.Add($l) }; Out-Line $l }
    Out-Line ('-- {0,-11} ran, {1,3} issue(s), {2,5:N1}s' -f $name, @($lines | Where-Object { $_ -match $IssuePattern }).Count, $t.Elapsed.TotalSeconds)
}

if (-not $matlabCmd) {
    foreach ($name in $matlabNames) {
        Out-Line ('-- {0,-11} not-run (needs MATLAB)' -f $name) -Always
        $notRun.Add($name)
    }
} else {
    $matlabOut = & $matlabCmd -batch $call 2>&1 | ForEach-Object { "$_" }
    $matlabExit = $LASTEXITCODE
    $sawSummary = $false
    foreach ($l in $matlabOut) {
        if ($l -match $IssuePattern) { $issues.Add($l); Out-Line $l; continue }
        if ($l -match '^verify\(matlab\):') { $sawSummary = $true; Out-Line $l; continue }
        if ($l -match '^(warning: check|baseline )') { Out-Line $l -Always; continue }
        if ($l -match '^\s*$|Trial License|^ERROR: MATLAB error Exit Status') { continue }
        Out-Line $l -Always
    }
    if (-not $sawSummary) {
        $l = "matlab:0:0: error: [run/matlab] MATLAB exited with code $matlabExit before printing a summary. See $log."
        $issues.Add($l); Out-Line $l
        foreach ($name in $matlabNames) {
            Out-Line ('-- {0,-11} not-run (MATLAB exited {1} before a summary)' -f $name, $matlabExit) -Always
            $notRun.Add($name)
        }
    }
}

$issues | Set-Content (Join-Path $reportDir 'issues.txt')
if ($Quiet -and $issues.Count) {
    $issues | & (Join-Path $PSScriptRoot 'summarize.ps1') | ForEach-Object { Write-Output $_ }
}
$byCheck = ($issues | ForEach-Object { if ($_ -match $IssuePattern) { $Matches.check } } |
    Group-Object | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ' '
if ($issues.Count) { $status = 'FAIL'; $exitCode = 1 }
elseif ($notRun.Count) { $status = 'partial'; $exitCode = 2 }
else { $status = 'PASS'; $exitCode = 0 }
$summary = "verify: $status, $($issues.Count) issue(s)"
if ($byCheck) { $summary += " ($byCheck)" }
if ($notRun.Count) { $summary += ", $($notRun.Count) not-run" }
$summary += ", {0:N1}s, log {1}" -f $clock.Elapsed.TotalSeconds, (Resolve-Path -Relative $log)
Out-Line $summary -Always

Get-ChildItem (Join-Path $root 'reports') -Directory | Sort-Object Name -Descending |
    Select-Object -Skip $KeepReports | Remove-Item -Recurse -Force
exit $exitCode
