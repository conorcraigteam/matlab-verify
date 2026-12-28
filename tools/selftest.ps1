# End-to-end self test: every check catches its sample_bad case, baselines
# accept/stale/ratchet correctly, and the default target passes clean.
# Those proofs run only when MATLAB is installed. Their assertions are unchanged.
# A no-MATLAB probe always runs: it must list every check and refuse to pass.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
Set-Location $root
$verify = Join-Path $PSScriptRoot 'verify.ps1'
$failures = [System.Collections.Generic.List[string]]::new()

function Invoke-Verify([string[]]$VerifyArgs) {
    $out = & pwsh -NoLogo -NoProfile -File $verify @VerifyArgs 2>&1 | ForEach-Object { "$_" }
    [pscustomobject]@{ Exit = $LASTEXITCODE; Out = $out }
}
function Assert([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Output "ok    $What" } else { Write-Output "FAIL  $What"; $failures.Add($What) }
}

# Same discovery as tools/verify.ps1: configured Windows path, else matlab on PATH.
$defaultMatlab = 'C:\Program Files\MATLAB\R2026b\bin\matlab.exe'
$matlabHere = (Test-Path -LiteralPath $defaultMatlab) -or [bool](Get-Command matlab -ErrorAction SilentlyContinue)

Write-Output '== no MATLAB: each check is ran or not-run, and the run is partial'
$missingMatlab = Join-Path $PSScriptRoot 'no-such-matlab.exe'
$probe = Invoke-Verify @('-Matlab', $missingMatlab, '-Target', 'sample/src/movingAverage.m')
foreach ($line in @($probe.Out | Where-Object { $_ -match '^(-- |verify: )' })) { Write-Output $line }
Assert ($probe.Exit -eq 2) 'no-MATLAB verify exits 2 (partial)'
Assert ([bool]($probe.Out -match '(?m)^verify: partial\b')) 'no-MATLAB verify status is partial'
Assert (-not [bool]($probe.Out -match '(?m)^verify: PASS\b')) 'no-MATLAB verify does not PASS'
$matlabChecks = @('parse', 'lint', 'compat', 'complexity', 'deps', 'tests', 'types', 'naming')
foreach ($name in $matlabChecks) {
    Assert ([bool]($probe.Out -match "(?m)^--\s+$name\s+not-run \(needs MATLAB\)\s*$")) "$name is not-run (needs MATLAB)"
}
$needLines = @($probe.Out | Where-Object { $_ -match 'not-run \(needs MATLAB\)' })
Assert ($needLines.Count -eq $matlabChecks.Count) 'one not-run line per MATLAB check'
Assert ([bool]($probe.Out -match '(?m)^--\s+style\s+ran\b')) 'style ran without MATLAB'

Write-Output '== no MATLAB: a missing explicit path is rejected'
$missingPath = Invoke-Verify @('-Matlab', $missingMatlab, '-Target', 'sample/src/doesNotExist.m')
$missingText = $missingPath.Out -join "`n"
Assert ($missingPath.Exit -eq 1) 'missing explicit path exits 1'
Assert ($missingText -match "Path 'sample/src/doesNotExist\.m' does not exist") 'missing explicit path is named'
Assert ($missingText -notmatch 'mh_style\.py') 'missing explicit path is not reported as mh_style.py'
$printedMissing = Invoke-Verify @('-PrintMatlabCall', '-Target', 'sample/src/doesNotExist.m')
Assert ($printedMissing.Exit -ne 0) 'printing the MATLAB command rejects a missing path'
$absExisting = [IO.Path]::GetFullPath((Join-Path $root 'sample/src/movingAverage.m'))
$printedAbs = Invoke-Verify @('-PrintMatlabCall', '-Target', $absExisting)
Assert ($printedAbs.Exit -eq 0) 'existing absolute path is accepted'
$absMatlab = [IO.Path]::GetFullPath((Join-Path $root 'matlab'))
$printedAbsPair = Invoke-Verify @('-PrintMatlabCall', '-Target', "$absExisting $absMatlab")
$printedAbsPairText = $printedAbsPair.Out -join "`n"
Assert ($printedAbsPair.Exit -eq 0) 'two existing absolute paths are accepted'
Assert ($printedAbsPairText -match "sample/src/movingAverage\.m") 'absolute path list keeps the file'
Assert ($printedAbsPairText -match "'matlab'") 'absolute path list keeps the folder'
$spacedDir = Join-Path ([IO.Path]::GetTempPath()) ('verify path ' + [guid]::NewGuid().ToString('n'))
New-Item -ItemType Directory -Path $spacedDir | Out-Null
try {
    $spacedFile = Join-Path $spacedDir 'movingAverage.m'
    Copy-Item -LiteralPath (Join-Path $root 'sample/src/movingAverage.m') -Destination $spacedFile
    $printedSpaced = Invoke-Verify @('-PrintMatlabCall', '-Target', $spacedFile)
    Assert ($printedSpaced.Exit -eq 0) 'existing path with spaces is accepted'
}
finally {
    Remove-Item -LiteralPath $spacedDir -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Output '== no MATLAB: an explicit non-.m path is rejected'
$nonMatlabFile = Invoke-Verify @('-Matlab', $missingMatlab, '-Target', 'README.md')
$nonMatlabFileText = $nonMatlabFile.Out -join "`n"
Assert ($nonMatlabFile.Exit -eq 1) 'explicit non-.m file exits 1'
Assert ($nonMatlabFileText -match "Path 'README\.md' is not a \.m file or a folder that contains \.m files") 'explicit non-.m file is named'
Assert ($nonMatlabFileText -notmatch '(?m)^--\s+style\s+ran\b') 'explicit non-.m file does not run style'
$emptyMatlabFolder = Invoke-Verify @('-Matlab', $missingMatlab, '-Target', 'tools')
$emptyMatlabFolderText = $emptyMatlabFolder.Out -join "`n"
Assert ($emptyMatlabFolder.Exit -eq 1) 'folder with no .m files exits 1'
Assert ($emptyMatlabFolderText -match "Path 'tools' is not a \.m file or a folder that contains \.m files") 'folder with no .m files is named'
Assert ($emptyMatlabFolderText -notmatch '(?m)^--\s+style\s+ran\b') 'folder with no .m files does not run style'
$printedNonM = Invoke-Verify @('-PrintMatlabCall', '-Target', 'README.md')
Assert ($printedNonM.Exit -ne 0) 'printing the MATLAB command rejects a non-.m path'
$printedMatlabFolder = Invoke-Verify @('-PrintMatlabCall', '-Target', 'sample/src')
Assert ($printedMatlabFolder.Exit -eq 0) 'folder that contains .m files is accepted'

Write-Output '== no MATLAB: a style error still fails the run'
$badStyle = Invoke-Verify @('-Matlab', $missingMatlab, '-MatlabChecks', 'parse', '-Target', 'sample_bad/style/badlySpaced.m')
Assert ($badStyle.Exit -eq 1) 'style error without MATLAB exits 1'
Assert ([bool]($badStyle.Out -match '(?m)^verify: FAIL\b')) 'style error without MATLAB is FAIL'
Assert (-not [bool]($badStyle.Out -match '(?m)^verify: partial\b')) 'style error is not partial'
Assert ([bool]($badStyle.Out -match '(?m)^--\s+style\s+ran\b')) 'style ran and reported an error'
Assert ([bool]($badStyle.Out -match '\[style/whitespace_assignment\]')) 'style error is reported'
Assert ([bool]($badStyle.Out -match '(?m)^--\s+parse\s+not-run \(needs MATLAB\)\s*$')) 'parse is still not-run when style fails'

Write-Output '== no MATLAB: quiet mode prints a crashed external check once'
$crashed = Invoke-Verify @('-Matlab', $missingMatlab, '-MatlabChecks', 'parse', '-ExternalChecks', 'nosuch', '-Target', 'sample/src/movingAverage.m', '-Quiet')
$crashHits = @($crashed.Out | Where-Object { $_ -match '\[nosuch/crashed\]' })
Assert ($crashHits.Count -eq 1) 'quiet mode prints a crashed external check once'
Assert ([bool]($crashed.Out -match '(?m)^--\s+nosuch\s+not-run\b')) 'crashed external check still prints not-run'
Assert ($crashed.Exit -eq 1) 'crashed external check fails the run'

Write-Output '== no MATLAB: quiet, folder, empty set, untracked, grouping'
$quiet = Invoke-Verify @('-Matlab', $missingMatlab, '-Target', 'sample/src/movingAverage.m', '-Quiet')
$quietText = $quiet.Out -join "`n"
Assert ($quietText -match '(?m)^verify: file set: explicit paths$') 'quiet prints the file set'
Assert ($quietText -match '(?m)^verify: files: sample/src/movingAverage\.m$') 'quiet prints the file list'
Assert ($quietText -match '(?m)^--\s+parse\s+not-run \(needs MATLAB\)\s*$') 'quiet prints not-run lines'
Assert ($quietText -match '(?m)^verify: partial\b') 'quiet prints one summary line'
$folder = Invoke-Verify @('-Matlab', $missingMatlab, '-Target', 'sample_bad/style', '-Quiet')
$folderText = $folder.Out -join "`n"
Assert ($folderText -match 'sample_bad/style/badlySpaced\.m:.*\[style/whitespace_assignment\]') 'folder target checks .m files under it'
Assert ($folderText -notmatch 'sample/src/') 'folder target skips the rest of the repository'
$emptyCloneRoot = Join-Path ([IO.Path]::GetTempPath()) ('verify empty ' + [guid]::NewGuid().ToString('n'))
$emptyClone = Join-Path $emptyCloneRoot 'repo'
try {
    $null = git clone --quiet --no-hardlinks $root $emptyClone
    $cloneKeep = Join-Path $emptyClone 'baselines/.gitkeep'
    [IO.File]::WriteAllBytes($cloneKeep, [IO.File]::ReadAllBytes($cloneKeep) + [byte]10)
    Push-Location $emptyClone
    try { $empty = Invoke-Verify @('-Matlab', $missingMatlab, '-Quiet') }
    finally { Pop-Location }
}
finally { Remove-Item -LiteralPath $emptyCloneRoot -Recurse -Force -ErrorAction SilentlyContinue }
$emptyText = $empty.Out -join "`n"
Assert ($empty.Exit -eq 2) 'dirty tree with no edited .m files exits 2 without MATLAB'
Assert ($emptyText -match '(?m)^verify: file set: working tree \(staged and unstaged\)$') 'dirty tree with no .m files stays on the working tree'
Assert ($emptyText -match '(?m)^verify: files: \(none\)$') 'dirty tree with no .m files does not use the branch diff'
Assert ($emptyText -match '(?m)^--\s+style\s+not-run \(no files\)\s*$') 'empty file set without MATLAB is style not-run (no files)'
$untracked = Join-Path $root 'sample/src/untrackedProbe.m'
$beforeUnt = Invoke-Verify @('-Matlab', $missingMatlab, '-Quiet')
$beforeUntText = $beforeUnt.Out -join "`n"
try {
    Copy-Item -LiteralPath (Join-Path $root 'sample/src/movingAverage.m') -Destination $untracked
    $unt = Invoke-Verify @('-Matlab', $missingMatlab, '-Quiet')
}
finally { Remove-Item -LiteralPath $untracked -ErrorAction SilentlyContinue }
$untText = $unt.Out -join "`n"
$beforeSet = [regex]::Match($beforeUntText, '(?m)^verify: file set: .+$').Value
$beforeFiles = [regex]::Match($beforeUntText, '(?m)^verify: files: .+$').Value
$afterSet = [regex]::Match($untText, '(?m)^verify: file set: .+$').Value
$afterFiles = [regex]::Match($untText, '(?m)^verify: files: .+$').Value
Assert ($beforeSet -and ($afterSet -ceq $beforeSet)) 'untracked .m files do not change the file set'
Assert ($beforeFiles -and ($afterFiles -ceq $beforeFiles)) 'untracked .m files do not change the file list'
Assert ($untText -notmatch 'untrackedProbe') 'untracked .m files are not checked'
$groupDir = Join-Path $root 'reports/selftest-group'
New-Item -ItemType Directory -Force $groupDir | Out-Null
$groupFile = Join-Path $groupDir 'manyBad.m'
$groupBody = @(
    'function many = manyBad(values)', '%MANYBAD Many assignment spacing errors.', 'arguments',
    '    values (:,1) double', 'end', 'arguments (Output)', '    many (1,1) double', 'end'
) + (0..40 | ForEach-Object { "many=$_;" }) + @('end')
try {
    Set-Content -LiteralPath $groupFile -Value $groupBody
    $grouped = Invoke-Verify @('-Matlab', $missingMatlab, '-Target', 'reports/selftest-group/manyBad.m', '-Quiet')
}
finally { Remove-Item -LiteralPath $groupDir -Recurse -Force -ErrorAction SilentlyContinue }
Assert ([bool]($grouped.Out -match '\(x41; also lines ')) 'more than 40 issue lines are grouped by file and check'

if ($matlabHere) {
    Write-Output '== sample_bad: each check catches its case'
    $bad = Invoke-Verify @('-Target', 'sample_bad', '-Quiet')
    Assert ($bad.Exit -eq 1) 'sample_bad exits 1'
    $expected = [ordered]@{
        'parse/*'                 = 'sample_bad/parse/brokenSyntax.m'
        'lint/FCNIL'              = 'sample_bad/lint/oversizedReport.m'
        'lint/FCNOL'              = 'sample_bad/lint/oversizedReport.m'
        'lint/FCNLL'              = 'sample_bad/lint/oversizedReport.m'
        'lint/MNCSN'              = 'sample_bad/lint/oversizedReport.m'
        'lint/LLMNC'              = 'sample_bad/lint/oversizedReport.m'
        'compat/compatR2024b'     = 'sample_bad/compat/usesNewerFunctions.m'
        'compat/compatR2026a'     = 'sample_bad/compat/usesNewerFunctions.m'
        'complexity/CABE'         = 'sample_bad/complexity/classifyReading.m'
        'deps/cycle'              = 'sample_bad/deps/cycleFirst.m'
        'deps/unresolved'         = 'sample_bad/deps/callsMissingHelper.m'
        'deps/product'            = 'sample_bad/deps/usesCoderProduct.m'
        'style/whitespace_assignment' = 'sample_bad/style/badlySpaced.m'
        'tests/failed'            = 'sample_bad/tests/FailingTest.m'
        'types/noInputBlock'      = 'sample_bad/types/missingTypes.m'
        'naming/variableName'     = 'sample_bad/naming/badNaming.m'
    }
    foreach ($tag in $expected.Keys) {
        $file = $expected[$tag]
        $hit = $bad.Out | Where-Object { $_.StartsWith("${file}:") -and $_ -like "*: ``[$tag``]*" }
        Assert ([bool]$hit) "$tag reported for $file"
    }
    Assert (-not ($bad.Out -match '/crashed\]')) 'no check crashed'

    Write-Output '== baselines'
    $baseline = Join-Path $root 'baselines/complexity.txt'
    $one = @('-MatlabChecks', 'complexity', '-ExternalChecks', '', '-Target', 'sample_bad/complexity', '-Quiet')
    $issue = (Invoke-Verify $one).Out | Where-Object { $_ -match '\[complexity/CABE\]' } | Select-Object -First 1
    $key = $issue -replace '^(.+?):\d+:\d+: ', '$1: '
    try {
        Set-Content $baseline $key
        Assert ((Invoke-Verify $one).Exit -eq 0) 'baselined issue is accepted'
        Set-Content $baseline @($key, 'sample_bad/gone.m: error: [complexity/CABE] fixed long ago')
        $stale = Invoke-Verify $one
        Assert ($stale.Exit -eq 1 -and ($stale.Out -match '\[complexity/baseline\]')) 'stale baseline entry fails'
        $null = Invoke-Verify ($one + '-Update')
        Assert (@(Get-Content $baseline).Count -eq 1) 'update-baselines removes stale entry only'
        Set-Content $baseline ''
        $upd = Invoke-Verify ($one + '-Update')
        Assert (($upd.Out -match 'refusing to add') -and -not (Get-Content $baseline -Raw).Trim()) 'update-baselines refuses additions'
    }
    finally { Remove-Item $baseline -ErrorAction SilentlyContinue }
} else {
    Write-Output '== sample_bad: each check catches its case'
    Write-Output 'not-run (needs MATLAB)'
    Write-Output '== baselines'
    Write-Output 'not-run (needs MATLAB)'
}

Write-Output '== just verify expands to valid PowerShell'
$dry = (& just --dry-run verify 2>&1 | Out-String).Trim()
$tokens = $null
$parseErrors = $null
$null = [Management.Automation.Language.Parser]::ParseInput($dry, [ref]$tokens, [ref]$parseErrors)
Assert ($parseErrors.Count -eq 0) 'just verify dry-run parses as PowerShell'
Assert ($dry.StartsWith('& ')) 'just verify invokes the script with &'
$checkDir = Join-Path $root 'matlab/+verify/+checks'
foreach ($name in $matlabChecks) {
    Assert (Test-Path -LiteralPath (Join-Path $checkDir "$name.m")) "$name lives in matlab/+verify/+checks/$name.m"
}
Assert (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'checks/style.ps1')) 'style lives in tools/checks/style.ps1'
$fixDry = (& just --dry-run fix 2>&1 | Out-String)
Assert ($fixDry -match 'mh_style --fix') 'fix recipe runs mh_style --fix'
$fixCopyDir = Join-Path $root 'reports/selftest-fix'
New-Item -ItemType Directory -Force $fixCopyDir | Out-Null
try {
    $fixCopy = Join-Path $fixCopyDir 'badlySpaced.m'
    Copy-Item -LiteralPath (Join-Path $root 'sample_bad/style/badlySpaced.m') -Destination $fixCopy
    $fixOut = (& python -m miss_hit_core.mh_style --fix $fixCopy 2>&1 | Out-String)
    Assert ($fixOut -match '\[whitespace_assignment\]') 'mh_style --fix reports the raw MISS_HIT rule'
    Assert ($fixOut -notmatch '(?m)^.+:\d+:\d+: (error|warning): \[') 'mh_style --fix does not print contract issue lines'
}
finally { Remove-Item -LiteralPath $fixCopyDir -Recurse -Force -ErrorAction SilentlyContinue }

# verify.run files (:,1) is a column. A comma join is a row and is rejected for two or more paths.
Write-Output '== multiple paths: file cell is a column, check names stay a row'
$printed = Invoke-Verify @('-PrintMatlabCall', '-Target', 'matlab sample')
$cmd = ($printed.Out -join "`n").Trim()
Write-Output $cmd
Assert ($printed.Exit -eq 0) 'printing the MATLAB command exits 0'
$checkCell = '{' + (($matlabChecks | ForEach-Object { "'$_'" }) -join ',') + '}'
Assert ($cmd.Contains("verify.run($checkCell, {'matlab';'sample'},")) 'files are an N-by-1 cell and check names stay a row'
Assert (-not $cmd.Contains("{'matlab','sample'}")) 'file cell is not a comma-separated row'

if ($matlabHere) {
    Write-Output '== matlab/ and sample/ pass'
    $clean = Invoke-Verify @('-Target', 'matlab sample', '-Quiet')
    $clean.Out | Select-Object -Last 1
    Assert ($clean.Exit -eq 0) 'matlab and sample pass'

    Write-Output '== clean tree uses the branch diff, not the whole tree'
    $branch = Invoke-Verify @('-Quiet')
    $branchText = $branch.Out -join "`n"
    $branch.Out | Select-Object -Last 1
    Assert ($branchText -match '(?m)^verify: file set: branch vs base \(') 'clean tree uses branch vs base'
    $baseRef = (& git -C $root symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>$null)
    if (-not $baseRef) {
        foreach ($candidate in @('origin/main', 'origin/master', 'main', 'master')) {
            $null = & git -C $root rev-parse --verify --quiet $candidate
            if ($LASTEXITCODE -eq 0) { $baseRef = $candidate; break }
        }
    }
    $mergeBase = (& git -C $root merge-base HEAD "$baseRef").Trim()
    $expectedBranch = @(
        & git -C $root diff --name-only --diff-filter=ACMR $mergeBase HEAD |
            ForEach-Object { $_ -replace '\\', '/' } |
            Where-Object { $_ -match '\.m$' -and (Test-Path -LiteralPath (Join-Path $root $_)) }
    )
    $shownBranch = if ($expectedBranch.Count) { $expectedBranch -join ' ' } else { '(none)' }
    Assert ($branchText -match "(?m)^verify: files: $([regex]::Escape($shownBranch))$") 'clean tree lists the branch .m diff'
    if (-not $expectedBranch.Count) { Assert ($branch.Exit -eq 0) 'clean branch that matches its base passes' }

    Write-Output '== config walk from a subdirectory, explicit path only'
    Push-Location (Join-Path $root 'sample/src')
    try {
        $fromSub = Invoke-Verify @('-Target', 'resampleUniform.m', '-Quiet')
    }
    finally { Pop-Location }
    $subText = $fromSub.Out -join "`n"
    Assert ($fromSub.Exit -eq 0) 'subdirectory verify passes'
    Assert ($subText -match '(?m)^verify: file set: explicit paths$') 'subdirectory run is explicit paths'
    Assert ($subText -match '(?m)^verify: files: sample/src/resampleUniform\.m$') 'subdirectory path is only that file'
    Assert ($subText -match 'SignalFunctionsTest/') 'subdirectory run executes the dependent test'
    Assert ($subText -notmatch 'SensorLogTest') 'subdirectory run skips the independent test'

    Write-Output '== dirty file: that file and its dependent tests only'
    $sampleFile = Join-Path $root 'sample/src/resampleUniform.m'
    $original = [IO.File]::ReadAllBytes($sampleFile)
    try {
        $suffix = [Text.Encoding]::UTF8.GetBytes("`r`n% scope probe`r`n")
        [IO.File]::WriteAllBytes($sampleFile, $original + $suffix)
        $scoped = Invoke-Verify @('-Quiet')
    }
    finally { [IO.File]::WriteAllBytes($sampleFile, $original) }
    $scopeText = $scoped.Out -join "`n"
    Assert ($scoped.Exit -eq 0) 'scoped verify passes'
    Assert ($scopeText -match '(?m)^verify: file set: working tree \(staged and unstaged\)$') 'dirty tree uses the working tree'
    Assert ($scopeText -match '(?m)^verify: files: sample/src/resampleUniform\.m$') 'dirty run checks only that file'
    Assert ($scopeText -match 'SignalFunctionsTest/') 'dependent test runs'
    Assert ($scopeText -notmatch 'SensorLogTest') 'independent test does not run'

    Write-Output '== empty file set with MATLAB skips style and still passes'
    $emptyMatlabRoot = Join-Path ([IO.Path]::GetTempPath()) ('verify empty matlab ' + [guid]::NewGuid().ToString('n'))
    $emptyMatlabClone = Join-Path $emptyMatlabRoot 'repo'
    try {
        $null = git clone --quiet --no-hardlinks $root $emptyMatlabClone
        $cloneKeepMatlab = Join-Path $emptyMatlabClone 'baselines/.gitkeep'
        [IO.File]::WriteAllBytes($cloneKeepMatlab, [IO.File]::ReadAllBytes($cloneKeepMatlab) + [byte]10)
        Push-Location $emptyMatlabClone
        try { $emptyMatlab = Invoke-Verify @() }
        finally { Pop-Location }
    }
    finally { Remove-Item -LiteralPath $emptyMatlabRoot -Recurse -Force -ErrorAction SilentlyContinue }
    $emptyMatlabText = $emptyMatlab.Out -join "`n"
    Assert ($emptyMatlab.Exit -eq 0) 'empty file set with MATLAB exits 0'
    Assert ($emptyMatlabText -match '(?m)^verify: files: \(none\)$') 'empty MATLAB run has no files'
    Assert ($emptyMatlabText -match '(?m)^--\s+style\s+skipped \(no files\)\s*$') 'empty file set with MATLAB skips style'
    Assert ($emptyMatlabText -notmatch 'not-run') 'style skip with MATLAB is not not-run'
} else {
    Write-Output '== matlab/ and sample/ pass'
    Write-Output 'not-run (needs MATLAB)'
    Write-Output '== clean tree uses the branch diff, not the whole tree'
    Write-Output 'not-run (needs MATLAB)'
    Write-Output '== config walk from a subdirectory, explicit path only'
    Write-Output 'not-run (needs MATLAB)'
    Write-Output '== dirty file: that file and its dependent tests only'
    Write-Output 'not-run (needs MATLAB)'
    Write-Output '== empty file set with MATLAB skips style and still passes'
    Write-Output 'not-run (needs MATLAB)'
}

if ($failures.Count) { Write-Output "selftest: FAIL ($($failures.Count))"; exit 1 }
if (-not $matlabHere) { Write-Output 'selftest: partial'; exit 2 }
Write-Output 'selftest: PASS'
