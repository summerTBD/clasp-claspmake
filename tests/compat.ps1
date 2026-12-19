param(
    [string]$Exe = ''
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (-not $Exe) {
    $Exe = Join-Path $root 'bin/claspmake.exe'
    if (-not (Test-Path -LiteralPath $Exe)) { $Exe = Join-Path $root 'bin/claspmake' }
}
if (-not (Test-Path -LiteralPath $Exe)) {
    throw "claspmake binary not found: $Exe (run build.ps1 or build-linux.sh first)"
}
if (-not $env:CLASP_CLANG) {
    $defaultClang = 'E:\Dev_Evens\_LLVM\clang+llvm-23.1.7-x86_64-pc-windows-msvc\bin\clang.exe'
    if (Test-Path -LiteralPath $defaultClang) { $env:CLASP_CLANG = $defaultClang }
}

$work = Join-Path $root 'work/compat-tests'
if (Test-Path -LiteralPath $work) { Remove-Item -Recurse -Force -LiteralPath $work }
New-Item -ItemType Directory -Force -Path $work | Out-Null
$utf8 = New-Object System.Text.UTF8Encoding($false)
$script:passed = 0
$script:total = 0

function Write-Text {
    param([string]$Path, [string]$Text)
    $dir = Split-Path -Parent $Path
    if ($dir) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    [System.IO.File]::WriteAllText($Path, $Text, $utf8)
}

function New-Fixture {
    param([string]$Name)
    $dir = Join-Path $work $Name
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    return $dir
}

function Invoke-Tool {
    param([string]$Dir, [string[]]$ToolArgs)
    Push-Location -LiteralPath $Dir
    try {
        $global:LASTEXITCODE = 0
        $out = & $Exe @ToolArgs 2>&1 | Out-String
        $code = $LASTEXITCODE
        return [pscustomobject]@{ Out = $out; Code = $code }
    } finally {
        Pop-Location
    }
}

function Check {
    param([string]$Name, [bool]$Ok, [string]$Detail = '')
    $script:total += 1
    if ($Ok) {
        $script:passed += 1
        Write-Host "PASS  $Name"
    } else {
        Write-Host "FAIL  $Name  $Detail" -ForegroundColor Red
    }
}

function Lines {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return @() }
    return ((Get-Content -Raw -LiteralPath $Path) -replace "`r`n", "`n").Trim() -split "`n"
}

# ---------------------------------------------------------------------------
# 1. Tasks, deps, topological order, multiple goals, unknown goal.
# ---------------------------------------------------------------------------
$d = New-Fixture 'basic'
Write-Text (Join-Path $d 'append.ps1') @'
param([string]$Text)
Add-Content -LiteralPath 'log.txt' -Value $Text -Encoding utf8
'@
Write-Text (Join-Path $d 'Claspfile') @'
[task.first]
run = pwsh -NoProfile -File append.ps1 first

[task.second]
deps = ["first"]
run = pwsh -NoProfile -File append.ps1 second

[task.all]
deps = ["second"]
'@
$r = Invoke-Tool $d @('all')
$log = Lines (Join-Path $d 'log.txt')
Check 'tasks_topological_run' ($r.Code -eq 0 -and ($log -join ',') -eq 'first,second') "code=$($r.Code) log=$($log -join ',') out=$($r.Out)"
Check 'tasks_echo_recipe' ($r.Out -match 'append\.ps1 second') $r.Out
Remove-Item -LiteralPath (Join-Path $d 'log.txt') -Force -ErrorAction SilentlyContinue
$r = Invoke-Tool $d @('first', 'second')
$log = Lines (Join-Path $d 'log.txt')
Check 'multiple_goals' ($r.Code -eq 0 -and ($log -join ',') -eq 'first,second') "code=$($r.Code) log=$($log -join ',')"
$r = Invoke-Tool $d @('does-not-exist')
Check 'unknown_goal_error' ($r.Code -ne 0 -and $r.Out -match "no rule to make target 'does-not-exist'") "code=$($r.Code) out=$($r.Out)"

# ---------------------------------------------------------------------------
# 2. Incremental file target, dry-run, always-make.
# ---------------------------------------------------------------------------
$d = New-Fixture 'incremental'
Write-Text (Join-Path $d 'src.txt') 'one'
Write-Text (Join-Path $d 'copy.ps1') @'
param([string]$From, [string]$To)
Copy-Item -LiteralPath $From -Destination $To -Force
'@
Write-Text (Join-Path $d 'Claspfile') @'
[target.out.txt]
inputs = ["src.txt"]
outputs = ["out.txt"]
run = pwsh -NoProfile -File copy.ps1 src.txt out.txt
'@
$r = Invoke-Tool $d @('out.txt')
$outFile = Join-Path $d 'out.txt'
$firstTime = (Get-Item -LiteralPath $outFile).LastWriteTimeUtc
Check 'file_target_first_build' ($r.Code -eq 0 -and (Get-Content -Raw -LiteralPath $outFile).Trim() -eq 'one') "code=$($r.Code) out=$($r.Out)"
Start-Sleep -Milliseconds 120
$r = Invoke-Tool $d @('-n', 'out.txt')
Check 'file_target_up_to_date_dry_run' ($r.Code -eq 0 -and $r.Out -notmatch 'would run') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @('out.txt')
$secondTime = (Get-Item -LiteralPath $outFile).LastWriteTimeUtc
Check 'file_target_skips_recipe' ($r.Code -eq 0 -and $secondTime -eq $firstTime -and $r.Out -notmatch 'copy\.ps1') "code=$($r.Code) out=$($r.Out)"
Write-Text (Join-Path $d 'src.txt') 'two'
Start-Sleep -Milliseconds 120
$r = Invoke-Tool $d @('-n', 'out.txt')
Check 'file_target_rebuilds_after_input_change' ($r.Code -eq 0 -and $r.Out -match 'would run') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @('out.txt')
Check 'file_target_rebuild_content' ($r.Code -eq 0 -and (Get-Content -Raw -LiteralPath $outFile).Trim() -eq 'two') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @('-n', '-B', 'out.txt')
Check 'always_make_flag' ($r.Code -eq 0 -and $r.Out -match 'would run') "code=$($r.Code) out=$($r.Out)"

# ---------------------------------------------------------------------------
# 3. [package] compile, incremental, postbuild, clean.
# ---------------------------------------------------------------------------
$d = New-Fixture 'package'
Write-Text (Join-Path $d 'append.ps1') @'
Add-Content -LiteralPath 'log.txt' -Value 'post' -Encoding utf8
'@
Write-Text (Join-Path $d 'main.clsp') @'
package hello;

#include "std/libc.clsp"

func main() -> int {
    printf("ok\n");
    return 0;
}
'@
$runHello = if ($IsWindows) { 'bin\hello.exe' } else { 'bin/hello.exe' }
$pkgManifest = @'
[package]
name = "hello"
output = "bin/hello.exe"
postbuild = ["post"]

[task.post]
run = pwsh -NoProfile -File append.ps1

[task.run]
run = RUN_HELLO
'@
Write-Text (Join-Path $d 'Claspfile') $pkgManifest.Replace('RUN_HELLO', $runHello)
$r = Invoke-Tool $d @()
$hello = Join-Path (Join-Path $d 'bin') 'hello.exe'
Check 'package_build' ($r.Code -eq 0 -and (Test-Path -LiteralPath $hello)) "code=$($r.Code) out=$($r.Out)"
$runOut = if (Test-Path -LiteralPath $hello) { & $hello | Out-String } else { '' }
Check 'package_output_runs' ($runOut.Trim() -eq 'ok') "runOut=$runOut"
$postLog = Lines (Join-Path $d 'log.txt')
Check 'package_postbuild_ran' (($postLog -join ',') -eq 'post') "log=$($postLog -join ',')"
$stamp = (Get-Item -LiteralPath $hello).LastWriteTimeUtc
Start-Sleep -Milliseconds 120
$r = Invoke-Tool $d @('-n')
Check 'package_up_to_date' ($r.Code -eq 0 -and $r.Out -notmatch 'would run') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @()
$postLog = Lines (Join-Path $d 'log.txt')
Check 'package_skips_postbuild_when_clean' ($r.Code -eq 0 -and (Get-Item -LiteralPath $hello).LastWriteTimeUtc -eq $stamp -and ($postLog -join ',') -eq 'post') "code=$($r.Code) log=$($postLog -join ',')"
Write-Text (Join-Path $d 'main.clsp') @'
package hello;

#include "std/libc.clsp"

// changed: force incremental rebuild
func main() -> int {
    printf("ok\n");
    return 0;
}
'@
Start-Sleep -Milliseconds 120
$r = Invoke-Tool $d @('-n')
Check 'package_detects_source_change' ($r.Code -eq 0 -and $r.Out -match 'would run') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @()
$postLog = Lines (Join-Path $d 'log.txt')
Check 'package_rebuilds_and_postbuild' ($r.Code -eq 0 -and ($postLog -join ',') -eq 'post,post') "code=$($r.Code) log=$($postLog -join ',')"
$r = Invoke-Tool $d @('clean')
Check 'package_clean' ($r.Code -eq 0 -and -not (Test-Path -LiteralPath $hello) -and -not (Test-Path -LiteralPath (Join-Path $d 'package.ll'))) "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @('run')
Check 'package_run_builds_first' ($r.Code -eq 0 -and $r.Out -match '(?m)^ok\s*$') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @('clean')
Check 'package_clean_after_run' ($r.Code -eq 0 -and -not (Test-Path -LiteralPath $hello)) "code=$($r.Code) out=$($r.Out)"

# ---------------------------------------------------------------------------
# 3b. [package] with multiple link items (spawn argv quoting).
# ---------------------------------------------------------------------------
$d = New-Fixture 'linked'
Write-Text (Join-Path $d 'work/stub1.c') @'
int helper(void) { return 40; }
'@
Write-Text (Join-Path $d 'work/stub2.c') @'
int helper2(void) { return 2; }
'@
$clang = if ($env:CLASP_CLANG) { $env:CLASP_CLANG } else { 'clang' }
Push-Location -LiteralPath $d
try {
    & $clang -c 'work/stub1.c' -o 'work/stub1.obj'
    if ($LASTEXITCODE -ne 0) { throw 'stub1 compile failed' }
    & $clang -c 'work/stub2.c' -o 'work/stub2.obj'
    if ($LASTEXITCODE -ne 0) { throw 'stub2 compile failed' }
} finally {
    Pop-Location
}
Write-Text (Join-Path $d 'main.clsp') @'
package linked;

#include "std/libc.clsp"

extern "C" helper() -> int;
extern "C" helper2() -> int;

func main() -> int {
    printf("%d\n", helper() + helper2());
    return 0;
}
'@
Write-Text (Join-Path $d 'Claspfile') @'
[package]
name = "linked"
output = "bin/linked.exe"
link = ["work/stub1.obj", "work/stub2.obj"]
'@
$r = Invoke-Tool $d @()
$linked = Join-Path (Join-Path $d 'bin') 'linked.exe'
$linkedOut = if (Test-Path -LiteralPath $linked) { & $linked | Out-String } else { '' }
Check 'package_multiple_link_items' ($r.Code -eq 0 -and $linkedOut.Trim() -eq '42') "code=$($r.Code) out=$($r.Out) run=$linkedOut"

# ---------------------------------------------------------------------------
# 4. Graph errors: cycle, missing prerequisite, unknown key/section.
# ---------------------------------------------------------------------------
$d = New-Fixture 'cycle'
Write-Text (Join-Path $d 'Claspfile') @'
[task.a]
deps = ["b"]
[task.b]
deps = ["a"]
'@
$r = Invoke-Tool $d @('a')
Check 'cycle_error' ($r.Code -ne 0 -and $r.Out -match 'dependency cycle') "code=$($r.Code) out=$($r.Out)"

$d = New-Fixture 'missing-dep'
Write-Text (Join-Path $d 'Claspfile') @'
[task.a]
deps = ["nope"]
'@
$r = Invoke-Tool $d @('a')
Check 'missing_prerequisite_error' ($r.Code -ne 0 -and $r.Out -match "no rule to make target 'nope'") "code=$($r.Code) out=$($r.Out)"

$d = New-Fixture 'bad-key'
Write-Text (Join-Path $d 'Claspfile') @'
[task.a]
wat = "x"
'@
$r = Invoke-Tool $d @('a')
Check 'unknown_key_error' ($r.Code -ne 0 -and $r.Out -match 'unknown \[task\.a\] key: wat') "code=$($r.Code) out=$($r.Out)"

$d = New-Fixture 'bad-section'
Write-Text (Join-Path $d 'Claspfile') @'
[bogus]
x = 1
'@
$r = Invoke-Tool $d @()
Check 'unknown_section_error' ($r.Code -ne 0 -and $r.Out -match 'unknown section \[bogus\]') "code=$($r.Code) out=$($r.Out)"

$d = New-Fixture 'bad-array'
Write-Text (Join-Path $d 'Claspfile') @'
[target.no-recipe]
outputs = ["missing.txt"]
'@
$r = Invoke-Tool $d @('no-recipe')
Check 'no_recipe_for_missing_output' ($r.Code -ne 0 -and $r.Out -match "no recipe to build 'no-recipe'") "code=$($r.Code) out=$($r.Out)"

# ---------------------------------------------------------------------------
# 5. Variables, environment defaults, --var override, --list.
# ---------------------------------------------------------------------------
$d = New-Fixture 'variables'
Write-Text (Join-Path $d 'Claspfile') @'
[vars]
greet = "hello"
where = "${env:CLASPM_TEST_WHERE:-fallback}"

[target.greet]
desc = "${greet} in ${where}"
outputs = ["${where}/greeting.txt"]
'@
$env:CLASPM_TEST_WHERE = 'envdir'
$r = Invoke-Tool $d @('--list')
Remove-Item Env:CLASPM_TEST_WHERE -ErrorAction SilentlyContinue
Check 'vars_env_and_list' ($r.Code -eq 0 -and $r.Out -match 'hello in envdir' -and $r.Out -match 'envdir/greeting\.txt') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @('--list', '--var', 'greet=yo', '--var=where=cli')
Check 'vars_cli_override' ($r.Code -eq 0 -and $r.Out -match 'yo in cli' -and $r.Out -match 'cli/greeting\.txt') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @('--list')
Check 'vars_env_default' ($r.Code -eq 0 -and $r.Out -match 'hello in fallback') "code=$($r.Code) out=$($r.Out)"

# ---------------------------------------------------------------------------
# 6. -C, -f and upward manifest discovery.
# ---------------------------------------------------------------------------
$d = New-Fixture 'locate'
$proj = Join-Path $d 'proj'
$deep = Join-Path $proj 'deep'
New-Item -ItemType Directory -Force -Path $deep | Out-Null
Write-Text (Join-Path $proj 'append.ps1') @'
param([string]$Text)
Add-Content -LiteralPath 'log.txt' -Value $Text -Encoding utf8
'@
Write-Text (Join-Path $proj 'Claspfile') @'
[task.hello]
run = pwsh -NoProfile -File append.ps1 found
'@
$r = Invoke-Tool $deep @('hello')
$log = Lines (Join-Path $proj 'log.txt')
Check 'manifest_upward_search' ($r.Code -eq 0 -and ($log -join ',') -eq 'found') "code=$($r.Code) log=$($log -join ',') out=$($r.Out)"
Write-Text (Join-Path $proj 'Alt.build') @'
[task.alt]
run = pwsh -NoProfile -File append.ps1 altfile
'@
Remove-Item -LiteralPath (Join-Path $proj 'log.txt') -Force -ErrorAction SilentlyContinue
$r = Invoke-Tool $d @('-C', 'proj', '-f', 'Alt.build', 'alt')
$log = Lines (Join-Path $proj 'log.txt')
Check 'directory_and_file_flags' ($r.Code -eq 0 -and ($log -join ',') -eq 'altfile') "code=$($r.Code) log=$($log -join ',') out=$($r.Out)"

# ---------------------------------------------------------------------------
# 7. Recipe prefixes, failure propagation, output verification.
# ---------------------------------------------------------------------------
$d = New-Fixture 'recipes'
Write-Text (Join-Path $d 'append.ps1') @'
param([string]$Text)
Add-Content -LiteralPath 'log.txt' -Value $Text -Encoding utf8
'@
Write-Text (Join-Path $d 'Claspfile') @'
[task.quiet]
run = @pwsh -NoProfile -File append.ps1 quiet

[task.ign]
run = -pwsh -NoProfile -Command "exit 7"

[task.bad]
run = pwsh -NoProfile -Command "exit 3"

[target.lie]
outputs = ["expected.txt"]
run = pwsh -NoProfile -Command "exit 0"
'@
$r = Invoke-Tool $d @('quiet')
$log = Lines (Join-Path $d 'log.txt')
Check 'recipe_silent_prefix' ($r.Code -eq 0 -and $r.Out.Trim() -eq '' -and ($log -join ',') -eq 'quiet') "code=$($r.Code) out=$($r.Out) log=$($log -join ',')"
$r = Invoke-Tool $d @('ign')
Check 'recipe_ignore_failure_prefix' ($r.Code -eq 0 -and $r.Out -match 'ignored') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @('bad')
Check 'recipe_failure_propagates' ($r.Code -ne 0 -and $r.Out -match 'command failed') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @('lie')
Check 'recipe_must_create_output' ($r.Code -ne 0 -and $r.Out -match "did not create 'expected\.txt'") "code=$($r.Code) out=$($r.Out)"
# ---------------------------------------------------------------------------
# 7b. Pattern rules, pattern chains, automatic variables, order-only deps.
# ---------------------------------------------------------------------------
$d = New-Fixture 'patterns'
Write-Text (Join-Path $d 'copy.ps1') @'
param([string]$From, [string]$To)
Copy-Item -LiteralPath $From -Destination $To -Force
'@
Write-Text (Join-Path $d 'stem.ps1') @'
param([string]$Out, [string]$Stem)
Set-Content -LiteralPath $Out -Value $Stem -NoNewline
'@
Write-Text (Join-Path $d 'alpha.src') 'pattern-ok'
Write-Text (Join-Path $d 'Claspfile') @'
[rule.%.mid]
inputs = ["%.src"]
run = pwsh -NoProfile -File copy.ps1 $< $@

[rule.%.out]
inputs = ["%.mid"]
run = pwsh -NoProfile -File copy.ps1 $< $@

[rule.%.gen]
inputs = ["%.src"]
run = pwsh -NoProfile -File stem.ps1 $@ $*
'@
$r = Invoke-Tool $d @('alpha.out')
$alphaOut = Join-Path $d 'alpha.out'
$alphaMid = Join-Path $d 'alpha.mid'
Check 'pattern_chain_builds' ($r.Code -eq 0 -and (Test-Path -LiteralPath $alphaOut) -and (Test-Path -LiteralPath $alphaMid) -and (Get-Content -Raw -LiteralPath $alphaOut).Trim() -eq 'pattern-ok') "code=$($r.Code) out=$($r.Out)"
$stamp = (Get-Item -LiteralPath $alphaOut).LastWriteTimeUtc
Start-Sleep -Milliseconds 120
$r = Invoke-Tool $d @('-n', 'alpha.out')
Check 'pattern_chain_up_to_date' ($r.Code -eq 0 -and $r.Out -notmatch 'would run') "code=$($r.Code) out=$($r.Out)"
Write-Text (Join-Path $d 'alpha.src') 'pattern-changed'
Start-Sleep -Milliseconds 120
$r = Invoke-Tool $d @('-n', 'alpha.out')
$would = ([regex]::Matches($r.Out, 'would run')).Count
Check 'pattern_chain_rebuild_plan' ($r.Code -eq 0 -and $would -eq 2) "code=$($r.Code) would=$would out=$($r.Out)"
$r = Invoke-Tool $d @('alpha.out')
Check 'pattern_chain_rebuilds' ($r.Code -eq 0 -and (Get-Content -Raw -LiteralPath $alphaOut).Trim() -eq 'pattern-changed') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @('alpha.gen')
$alphaGen = Join-Path $d 'alpha.gen'
Check 'auto_stem_variable' ($r.Code -eq 0 -and (Get-Content -Raw -LiteralPath $alphaGen).Trim() -eq 'alpha') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @('missing.out')
Check 'pattern_missing_input_error' ($r.Code -ne 0 -and $r.Out -match "no rule to make target 'missing\.out'") "code=$($r.Code) out=$($r.Out)"

$d = New-Fixture 'autovars'
Write-Text (Join-Path $d 'one.in') '1'
Write-Text (Join-Path $d 'two.in') '2'
Write-Text (Join-Path $d 'record.ps1') @'
param([string]$Out, [Parameter(ValueFromRemainingArguments=$true)][string[]]$Items)
Set-Content -LiteralPath $Out -Value ($Items -join '|') -NoNewline
'@
Write-Text (Join-Path $d 'Claspfile') @'
[target.auto]
inputs = ["one.in", "two.in"]
outputs = ["auto.out"]
run = pwsh -NoProfile -File record.ps1 $@ $< $^ $$
'@
$r = Invoke-Tool $d @('auto')
$autoOut = Join-Path $d 'auto.out'
$autoText = if (Test-Path -LiteralPath $autoOut) { (Get-Content -Raw -LiteralPath $autoOut).Trim() } else { '' }
Check 'auto_vars_target_first_all_dollar' ($r.Code -eq 0 -and $autoText -eq 'one.in|one.in|two.in|$') "code=$($r.Code) text=$autoText out=$($r.Out)"

$d = New-Fixture 'orderonly'
Write-Text (Join-Path $d 'src.in') 'source'
Write-Text (Join-Path $d 'prep.ps1') @'
Add-Content -LiteralPath 'log.txt' -Value 'prep' -Encoding utf8
'@
Write-Text (Join-Path $d 'build.ps1') @'
param([Parameter(ValueFromRemainingArguments=$true)][string[]]$Order)
Add-Content -LiteralPath 'log.txt' -Value ('build:' + ($Order -join ',')) -Encoding utf8
Set-Content -LiteralPath 'order.out' -Value 'built' -NoNewline
'@
Write-Text (Join-Path $d 'Claspfile') @'
[task.prep]
run = pwsh -NoProfile -File prep.ps1

[target.order.out]
inputs = ["src.in"]
outputs = ["order.out"]
order_only = ["prep"]
run = pwsh -NoProfile -File build.ps1 $|
'@
$r = Invoke-Tool $d @('order.out')
$orderLog = Lines (Join-Path $d 'log.txt')
Check 'order_only_builds_and_auto_order_var' ($r.Code -eq 0 -and ($orderLog -join ',') -eq 'prep,build:prep') "code=$($r.Code) log=$($orderLog -join ',') out=$($r.Out)"
$orderStamp = (Get-Item -LiteralPath (Join-Path $d 'order.out')).LastWriteTimeUtc
Start-Sleep -Milliseconds 120
$r = Invoke-Tool $d @('order.out')
$orderLog = Lines (Join-Path $d 'log.txt')
$sameStamp = (Get-Item -LiteralPath (Join-Path $d 'order.out')).LastWriteTimeUtc -eq $orderStamp
Check 'order_only_does_not_dirty_target' ($r.Code -eq 0 -and $sameStamp -and ($orderLog -join ',') -eq 'prep,build:prep,prep') "code=$($r.Code) log=$($orderLog -join ',') same=$sameStamp out=$($r.Out)"

$d = New-Fixture 'phony-target'
Write-Text (Join-Path $d 'append.ps1') @'
param([string]$Text)
Add-Content -LiteralPath 'log.txt' -Value $Text -Encoding utf8
'@
Write-Text (Join-Path $d 'Claspfile') @'
[target.record]
run = pwsh -NoProfile -File append.ps1 hit
'@
$null = Invoke-Tool $d @('record')
$r = Invoke-Tool $d @('record')
$log = Lines (Join-Path $d 'log.txt')
Check 'target_without_outputs_is_phony' ($r.Code -eq 0 -and ($log -join ',') -eq 'hit,hit') "code=$($r.Code) log=$($log -join ',') out=$($r.Out)"

# ---------------------------------------------------------------------------
# 7c. Multi-line arrays, include, direct argv recipes, -k.
# ---------------------------------------------------------------------------
$d = New-Fixture 'multiline'
Write-Text (Join-Path $d 'append.ps1') @'
param([string]$Text)
Add-Content -LiteralPath 'log.txt' -Value $Text -Encoding utf8
'@
Write-Text (Join-Path $d 'Claspfile') @'
[task.a]
run = @pwsh -NoProfile -File append.ps1 a

[task.b]
run = @pwsh -NoProfile -File append.ps1 b

[task.multi]
deps = [
    "a",
    "b",
]
run = @pwsh -NoProfile -File append.ps1 multi
'@
$r = Invoke-Tool $d @('multi')
$log = Lines (Join-Path $d 'log.txt')
Check 'multiline_array_and_at_prefix' ($r.Code -eq 0 -and ($log -join ',') -eq 'a,b,multi') "code=$($r.Code) log=$($log -join ',') out=$($r.Out)"

$d = New-Fixture 'include'
Write-Text (Join-Path $d 'shared.clasp') @'
[vars]
message = "included-ok"

[target.inc]
desc = "${message}"
outputs = ["inc.out"]
run = pwsh -NoProfile -File write_inc.ps1
'@
Write-Text (Join-Path $d 'write_inc.ps1') @'
Set-Content -LiteralPath 'inc.out' -Value 'included-ok' -NoNewline
'@
Write-Text (Join-Path $d 'Claspfile') @'
include = ["shared.clasp"]

[task.all]
deps = ["inc"]
'@
$r = Invoke-Tool $d @('all')
$incOut = Join-Path $d 'inc.out'
Check 'include_top_level' ($r.Code -eq 0 -and (Test-Path -LiteralPath $incOut) -and (Get-Content -Raw -LiteralPath $incOut).Trim() -eq 'included-ok') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @('--list')
Check 'include_shares_vars_and_targets' ($r.Code -eq 0 -and $r.Out -match 'inc\s+target\s+included-ok') "code=$($r.Code) out=$($r.Out)"

$d = New-Fixture 'argvrecipe'
Write-Text (Join-Path $d 'record.ps1') @'
param([Parameter(ValueFromRemainingArguments=$true)][string[]]$Items)
Add-Content -LiteralPath 'log.txt' -Value ($Items -join '|') -Encoding utf8
'@
Write-Text (Join-Path $d 'Claspfile') @'
[task.hello]
run = ["pwsh", "-NoProfile", "-File", "record.ps1", "argv", "ok", "two words"]
'@
$r = Invoke-Tool $d @('hello')
$log = Lines (Join-Path $d 'log.txt')
Check 'argv_recipe_preserves_spaces' ($r.Code -eq 0 -and ($log -join ',') -eq 'argv|ok|two words') "code=$($r.Code) log=$($log -join ',') out=$($r.Out)"

$d = New-Fixture 'keepgoing'
Write-Text (Join-Path $d 'append.ps1') @'
param([string]$Text)
Add-Content -LiteralPath 'log.txt' -Value $Text -Encoding utf8
'@
Write-Text (Join-Path $d 'Claspfile') @'
[task.bad]
run = pwsh -NoProfile -Command "exit 4"

[task.good]
run = pwsh -NoProfile -File append.ps1 good
'@
$r = Invoke-Tool $d @('-k', 'bad', 'good')
$log = Lines (Join-Path $d 'log.txt')
Check 'keep_going_runs_independent_goal' ($r.Code -ne 0 -and ($log -join ',') -eq 'good') "code=$($r.Code) log=$($log -join ',') out=$($r.Out)"
Remove-Item -LiteralPath (Join-Path $d 'log.txt') -Force -ErrorAction SilentlyContinue
$r = Invoke-Tool $d @('bad', 'good')
$log = Lines (Join-Path $d 'log.txt')
Check 'fail_fast_without_keep_going' ($r.Code -ne 0 -and ($log -join ',') -eq '') "code=$($r.Code) log=$($log -join ',') out=$($r.Out)"

$r = Invoke-Tool $d @('--version')
Check 'version_flag' ($r.Code -eq 0 -and $r.Out -match 'claspmake 0\.3\.0') "code=$($r.Code) out=$($r.Out)"

# ---------------------------------------------------------------------------
# 8. Generic clean removes declared outputs.
# ---------------------------------------------------------------------------
$d = New-Fixture 'cleanfile'
Write-Text (Join-Path $d 'touch.ps1') @'
Set-Content -LiteralPath 'artifact.txt' -Value 'artifact' -NoNewline
'@
Write-Text (Join-Path $d 'Claspfile') @'
[target.artifact.txt]
outputs = ["artifact.txt"]
run = pwsh -NoProfile -File touch.ps1
'@
$r = Invoke-Tool $d @('artifact.txt')
$built = Test-Path -LiteralPath (Join-Path $d 'artifact.txt')
$r = Invoke-Tool $d @('clean')
Check 'generic_clean_removes_outputs' ($r.Code -eq 0 -and $built -and -not (Test-Path -LiteralPath (Join-Path $d 'artifact.txt'))) "code=$($r.Code) out=$($r.Out) built=$built"

Write-Host ""
Write-Host ("{0} / {1} passed" -f $script:passed, $script:total) -ForegroundColor Cyan
if ($script:passed -ne $script:total) { exit 1 }
