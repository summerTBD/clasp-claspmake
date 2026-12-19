param(
    [string]$Exe = ''
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (-not $Exe) {
    $Exe = Join-Path $root 'bin\claspmake.exe'
    if (-not (Test-Path $Exe)) { $Exe = Join-Path $root 'bin/claspmake' }
}
if (-not (Test-Path $Exe)) { throw "claspmake_clsp binary not found: $Exe (run build.ps1 or build-linux.sh)" }
$claspRoot = Join-Path (Split-Path -Parent $root) 'clasp'
if (-not $env:CLASP) {
    $c = Join-Path $claspRoot 'clasp.exe'
    if (-not (Test-Path $c)) { $c = Join-Path $claspRoot 'clasp' }
    if (Test-Path $c) { $env:CLASP = $c }
}
if (-not $env:CLASP_CLANG) {
    $cl = 'E:\Dev_Evens\_LLVM\clang+llvm-23.1.7-x86_64-pc-windows-msvc\bin\clang.exe'
    if (Test-Path $cl) { $env:CLASP_CLANG = $cl }
}

$work = Join-Path $root 'work\tests'
if (Test-Path $work) { Remove-Item -Recurse -Force $work }
New-Item -ItemType Directory -Force -Path $work | Out-Null
$script:passed = 0
$script:total = 0

function Write-Text {
    param([string]$Path, [string]$Text)
    $dir = Split-Path -Parent $Path
    if ($dir) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    [IO.File]::WriteAllText($Path, $Text, [Text.UTF8Encoding]::new($false))
}

function Invoke-Tool {
    param([string]$Dir, [string[]]$ToolArgs)
    Push-Location -LiteralPath $Dir
    try {
        $global:LASTEXITCODE = 0
        $out = & $Exe @ToolArgs 2>&1 | Out-String
        $code = $LASTEXITCODE
        return [pscustomobject]@{ Out = $out; Code = $code }
    } finally { Pop-Location }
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

$r = Invoke-Tool $root @('--version')
Check 'version' ($r.Code -eq 0 -and $r.Out -match 'claspmake 0\.3\.0') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $root @('--help')
Check 'help' ($r.Code -eq 0 -and $r.Out -match '--list' -and $r.Out -match '--keep-going') "code=$($r.Code)"

# ---------------------------------------------------------------------------
# Real workspace manifests (present only in the local workspace checkout).
# ---------------------------------------------------------------------------
$easedit = Join-Path (Split-Path -Parent $root) 'Easedit'
if (Test-Path (Join-Path $easedit 'Claspfile')) {
    $r = Invoke-Tool $easedit @('--list')
    Check 'easedit_list_package' ($r.Code -eq 0 -and $r.Out -match 'name = easedit' -and $r.Out -match 'prebuild: prepare' -and $r.Out -match '_Easedit/bin/easedit\.exe') "code=$($r.Code) out=$($r.Out)"
    Check 'easedit_list_tasks_and_build' ($r.Out -match 'prepare\s+task' -and $r.Out -match 'test\s+task' -and $r.Out -match 'deps: build' -and $r.Out -match 'build\s+package' -and $r.Out -match 'deps: prepare') "out=$($r.Out)"
    Check 'easedit_vars_expanded' ($r.Out -match 'dev_root = E:/Dev_Evens' -and $r.Out -match 'lua_root = E:/Dev_Evens/_Lua/lua-5\.5\.1') "out=$($r.Out)"
}

$one = 'D:\ACM\__clasp\_1'
if (Test-Path (Join-Path $one 'Claspfile')) {
    $r = Invoke-Tool $one @('--list')
    Check 'one_list' ($r.Code -eq 0 -and $r.Out -match 'name = _1' -and $r.Out -match 'run\s+task' -and $r.Out -match 'deps: build' -and $r.Out -match 'build\s+package' -and $r.Out -match 'outputs: bin/_1\.exe') "code=$($r.Code) out=$($r.Out)"
}

# ---------------------------------------------------------------------------
# Full manifest: sections, multiline arrays, argv run, rule, includes.
# ---------------------------------------------------------------------------
$d = Join-Path $work 'full'
Write-Text (Join-Path $d 'shared.clasp') @'
[task.shared]
desc = "from shared"
run = @echo shared
'@
Write-Text (Join-Path $d 'more.clasp') @'
[target.more]
desc = "from more"
outputs = ["more.out"]
run = @echo more
'@
Write-Text (Join-Path $d 'Claspfile') @'
# hash comment
// slash comment
include = ["shared.clasp"]

[include]
files = ["more.clasp"]

[vars]
out = "build"
greeting = "hello world"

[build]
default = ["all", "test"]

[package]
name = "demo"
output = "bin/demo.exe"
link = [
  "a.obj",
  "b.lib",
]
prebuild = ["prepare"]
postbuild = ["install"]
inputs = ["c/helper.c"]

[target.obj]
desc = "compile object"
inputs = [
  "src/foo.c",
  "include/foo.h",
]
outputs = ["${out}/foo.o"]
order_only = ["prepare"]
run = clang -c src/foo.c -o build/foo.o

[target.objarg]
desc = "argv recipe"
inputs = ["src/a.c"]
outputs = ["build/a.o"]
run = ["clang", "-c", "src/a.c", "-o", "build/a.o"]

[task.all]
desc = "build all"
deps = ["obj"]

[task.prepare]
desc = "prepare"
deps = ["all"]

[task.install]
desc = "install"
run = @echo install

[rule.%.o]
desc = "pattern object"
inputs = ["%.c", "common.h"]
run = clang -c $< -o $@

[rule."%.gen"]
inputs = ["%.in"]
run = ["gen", $<, $@]
'@
$r = Invoke-Tool $d @('--list')
Check 'fixture_package' ($r.Code -eq 0 -and $r.Out -match 'name = demo' -and $r.Out -match 'output = bin/demo\.exe' -and $r.Out -match 'link: a\.obj, b\.lib' -and $r.Out -match 'prebuild: prepare' -and $r.Out -match 'postbuild: install' -and $r.Out -match 'inputs: c/helper\.c') "code=$($r.Code) out=$($r.Out)"
Check 'fixture_multiline_and_expand' ($r.Out -match 'inputs: src/foo\.c, include/foo\.h' -and $r.Out -match 'outputs: build/foo\.o' -and $r.Out -match 'order_only: prepare') "out=$($r.Out)"
Check 'fixture_argv_recipe' ($r.Out -match 'argv: clang, -c, src/a\.c, -o, build/a\.o') "out=$($r.Out)"
Check 'fixture_nodes' ($r.Out -match 'obj\s+target\s+compile object' -and $r.Out -match 'all\s+task\s+build all' -and $r.Out -match 'deps: obj' -and $r.Out -match 'objarg\s+target\s+argv recipe') "out=$($r.Out)"
Check 'fixture_rules' ($r.Out -match '%\.o\s+pattern pattern object' -and $r.Out -match 'inputs: %\.c, common\.h' -and $r.Out -match '%\.gen\s+pattern' -and $r.Out -match 'argv: gen, \$<, \$@') "out=$($r.Out)"
Check 'fixture_includes_default' ($r.Out -match 'shared\.clasp' -and $r.Out -match 'more\.clasp' -and $r.Out -match 'default: all, test') "out=$($r.Out)"

$sub = Join-Path $d 'deep/sub'
New-Item -ItemType Directory -Force -Path $sub | Out-Null
$r = Invoke-Tool $sub @('--list')
Check 'upward_search' ($r.Code -eq 0 -and $r.Out -match 'name = demo') "code=$($r.Code)"
$r = Invoke-Tool $root @('-C', $d, '--list')
Check 'dash_C' ($r.Code -eq 0 -and $r.Out -match 'name = demo') "code=$($r.Code)"
$r = Invoke-Tool $root @('-f', (Join-Path $d 'Claspfile'), '--list')
Check 'dash_f' ($r.Code -eq 0 -and $r.Out -match 'name = demo') "code=$($r.Code)"

# ---------------------------------------------------------------------------
# Variables, env defaults, ${os}/${exe_ext}, --var override.
# ---------------------------------------------------------------------------
$d = Join-Path $work 'vars'
Write-Text (Join-Path $d 'Claspfile') @'
[vars]
out = "build"
label = "${env:CP_MISSING_VAR:-fallback}"

[target.show]
desc = "${label}-${os}-${exe_ext}"
outputs = ["${out}/show.txt"]
run = @echo hi
'@
$r = Invoke-Tool $d @('--list')
Check 'vars_expand_env_default' ($r.Code -eq 0 -and $r.Out -match 'fallback-(windows-\.exe|linux)' -and $r.Out -match 'outputs: build/show\.txt') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @('--var', 'label=cli', '--list')
Check 'vars_cli_override' ($r.Code -eq 0 -and $r.Out -match 'cli-(windows-\.exe|linux)') "code=$($r.Code) out=$($r.Out)"

# ---------------------------------------------------------------------------
# Task graph/topological order, cycle detection, unknown goal.
# ---------------------------------------------------------------------------
$d = Join-Path $work 'basic'
Write-Text (Join-Path $d 'append.ps1') @'
param([string]$Text)
Add-Content -LiteralPath 'log.txt' -Value $Text -Encoding utf8
'@
Write-Text (Join-Path $d 'Claspfile') @'
[task.first]
run = @pwsh -NoProfile -File append.ps1 first

[task.second]
deps = ["first"]
run = @pwsh -NoProfile -File append.ps1 second

[task.all]
deps = ["second"]
'@
$r = Invoke-Tool $d @('all')
$log = Lines (Join-Path $d 'log.txt')
Check 'tasks_topological_run' ($r.Code -eq 0 -and ($log -join ',') -eq 'first,second') "code=$($r.Code) log=$($log -join ',') out=$($r.Out)"
$r = Invoke-Tool $d @('does-not-exist')
Check 'unknown_goal_error' ($r.Code -ne 0 -and $r.Out -match "no rule to make target 'does-not-exist'") "code=$($r.Code) out=$($r.Out)"

$d = Join-Path $work 'cycle'
Write-Text (Join-Path $d 'Claspfile') @'
[task.a]
deps = ["b"]
[task.b]
deps = ["a"]
'@
$r = Invoke-Tool $d @('a')
Check 'cycle_error' ($r.Code -ne 0 -and $r.Out -match 'dependency cycle') "code=$($r.Code) out=$($r.Out)"

$d = Join-Path $work 'missing-dep'
Write-Text (Join-Path $d 'Claspfile') @'
[task.a]
deps = ["nope"]
'@
$r = Invoke-Tool $d @('a')
Check 'missing_dep_error' ($r.Code -ne 0 -and $r.Out -match "no rule to make target 'nope'") "code=$($r.Code) out=$($r.Out)"

# ---------------------------------------------------------------------------
# Incremental file target, dry-run, always-make.
# ---------------------------------------------------------------------------
$d = Join-Path $work 'inc'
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
$stamp = (Get-Item -LiteralPath $outFile).LastWriteTimeUtc
Check 'file_target_build' ($r.Code -eq 0 -and (Get-Content -Raw -LiteralPath $outFile).Trim() -eq 'one') "code=$($r.Code) out=$($r.Out)"
Start-Sleep -Milliseconds 120
$r = Invoke-Tool $d @('-n', 'out.txt')
Check 'file_target_up_to_date' ($r.Code -eq 0 -and $r.Out -notmatch 'would run') "code=$($r.Code) out=$($r.Out)"
Start-Sleep -Milliseconds 120
$r = Invoke-Tool $d @('out.txt')
$stamp2 = (Get-Item -LiteralPath $outFile).LastWriteTimeUtc
Check 'file_target_skip_recipe' ($r.Code -eq 0 -and $stamp2 -eq $stamp -and $r.Out -notmatch 'copy\.ps1') "code=$($r.Code) out=$($r.Out)"
Write-Text (Join-Path $d 'src.txt') 'two'
Start-Sleep -Milliseconds 120
$r = Invoke-Tool $d @('-n', 'out.txt')
Check 'file_target_would_rebuild' ($r.Code -eq 0 -and $r.Out -match 'would run') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @('out.txt')
Check 'file_target_rebuild_content' ($r.Code -eq 0 -and (Get-Content -Raw -LiteralPath $outFile).Trim() -eq 'two') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @('-n', '-B', 'out.txt')
Check 'always_make_flag' ($r.Code -eq 0 -and $r.Out -match 'would run') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @('clean')
Check 'generic_clean' ($r.Code -eq 0 -and -not (Test-Path -LiteralPath $outFile) -and $r.Out -match 'cleaned') "code=$($r.Code) out=$($r.Out)"

# ---------------------------------------------------------------------------
# Package compile, incremental, postbuild, clean, run auto-build.
# ---------------------------------------------------------------------------
$d = Join-Path $work 'package'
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
Write-Text (Join-Path $d 'Claspfile') @'
[package]
name = "hello"
output = "bin/hello.exe"
postbuild = ["post"]

[task.post]
run = @pwsh -NoProfile -File append.ps1

[task.run]
run = bin\hello.exe
'@
$hello = Join-Path $d 'bin\hello.exe'
if (-not $IsWindows) { $hello = Join-Path $d 'bin/hello.exe' }
$r = Invoke-Tool $d @()
if (-not (Test-Path -LiteralPath $hello) -and $IsWindows) { $hello = Join-Path $d 'bin/hello.exe' }
Check 'package_build' ($r.Code -eq 0 -and (Test-Path -LiteralPath $hello)) "code=$($r.Code) out=$($r.Out)"
$runOut = if (Test-Path -LiteralPath $hello) { & $hello | Out-String } else { '' }
Check 'package_output_runs' ($runOut.Trim() -eq 'ok') "runOut=$runOut"
$postLog = Lines (Join-Path $d 'log.txt')
Check 'package_postbuild' (($postLog -join ',') -eq 'post') "log=$($postLog -join ',') out=$($r.Out)"
$stamp = (Get-Item -LiteralPath $hello).LastWriteTimeUtc
Start-Sleep -Milliseconds 120
$r = Invoke-Tool $d @('-n')
Check 'package_up_to_date' ($r.Code -eq 0 -and $r.Out -notmatch 'would run') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @()
$postLog = Lines (Join-Path $d 'log.txt')
Check 'package_skip_postbuild' ($r.Code -eq 0 -and (Get-Item -LiteralPath $hello).LastWriteTimeUtc -eq $stamp -and ($postLog -join ',') -eq 'post') "code=$($r.Code) log=$($postLog -join ',')"
Write-Text (Join-Path $d 'main.clsp') @'
package hello;

#include "std/libc.clsp"

// changed
func main() -> int {
    printf("ok\n");
    return 0;
}
'@
Start-Sleep -Milliseconds 120
$r = Invoke-Tool $d @('-n')
Check 'package_detects_change' ($r.Code -eq 0 -and $r.Out -match 'would run') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @()
$postLog = Lines (Join-Path $d 'log.txt')
Check 'package_rebuild_postbuild' ($r.Code -eq 0 -and ($postLog -join ',') -eq 'post,post') "code=$($r.Code) log=$($postLog -join ',')"
$r = Invoke-Tool $d @('clean')
Check 'package_clean' ($r.Code -eq 0 -and -not (Test-Path -LiteralPath $hello) -and -not (Test-Path -LiteralPath (Join-Path $d 'package.ll'))) "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @('run')
Check 'package_run_builds_first' ($r.Code -eq 0 -and $r.Out -match '(?m)^ok\s*$') "code=$($r.Code) out=$($r.Out)"

# ---------------------------------------------------------------------------
# Recipe prefixes, failure, -k keep-going, output verification.
# ---------------------------------------------------------------------------
$d = Join-Path $work 'recipes'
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

[task.good]
run = @pwsh -NoProfile -File append.ps1 good

[target.lie]
outputs = ["expected.txt"]
run = pwsh -NoProfile -Command "exit 0"
'@
$r = Invoke-Tool $d @('quiet')
$log = Lines (Join-Path $d 'log.txt')
Check 'recipe_silent_prefix' ($r.Code -eq 0 -and $r.Out.Trim() -eq '' -and ($log -join ',') -eq 'quiet') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @('ign')
Check 'recipe_ignore_failure' ($r.Code -eq 0 -and $r.Out -match 'ignored') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @('bad')
Check 'recipe_failure' ($r.Code -ne 0 -and $r.Out -match 'command failed') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $d @('-k', 'bad', 'good')
$log = Lines (Join-Path $d 'log.txt')
Check 'keep_going' ($r.Code -ne 0 -and ($log -join ',') -eq 'quiet,good') "code=$($r.Code) log=$($log -join ',') out=$($r.Out)"
$r = Invoke-Tool $d @('lie')
Check 'recipe_must_create_output' ($r.Code -ne 0 -and $r.Out -match "did not create 'expected\.txt'") "code=$($r.Code) out=$($r.Out)"

# ---------------------------------------------------------------------------
# Error diagnostics from parser.
# ---------------------------------------------------------------------------
$bad = Join-Path $work 'bad-section'
Write-Text (Join-Path $bad 'Claspfile') "[bogus]`nx = 1`n"
$r = Invoke-Tool $bad @('--list')
Check 'error_unknown_section' ($r.Code -ne 0 -and $r.Out -match 'unknown section') "code=$($r.Code) out=$($r.Out)"

$bad = Join-Path $work 'bad-key'
Write-Text (Join-Path $bad 'Claspfile') "[task.a]`nwat = 1`n"
$r = Invoke-Tool $bad @('--list')
Check 'error_unknown_key' ($r.Code -ne 0 -and $r.Out -match 'unknown \[task\.a\] key: wat') "code=$($r.Code) out=$($r.Out)"

$bad = Join-Path $work 'bad-array'
Write-Text (Join-Path $bad 'Claspfile') "[task.a]`ndeps = [`n  `"x`"`n"
$r = Invoke-Tool $bad @('--list')
Check 'error_unterminated_array' ($r.Code -ne 0 -and $r.Out -match 'unterminated array') "code=$($r.Code) out=$($r.Out)"

$r = Invoke-Tool $work @('-f', (Join-Path $work 'missing.clasp'), '--list')
Check 'error_missing_manifest' ($r.Code -ne 0 -and $r.Out -match 'cannot open') "code=$($r.Code) out=$($r.Out)"

$bad = Join-Path $work 'bad-dup'
Write-Text (Join-Path $bad 'Claspfile') "[package]`nname=`"a`"`n[package]`nname=`"b`"`n"
$r = Invoke-Tool $bad @('--list')
Check 'error_duplicate_package' ($r.Code -ne 0 -and $r.Out -match 'duplicate \[package\]') "code=$($r.Code) out=$($r.Out)"

$orphan = Join-Path ([IO.Path]::GetTempPath()) ("cm_nomanifest_" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $orphan | Out-Null
$r = Invoke-Tool $orphan @('--list')
Remove-Item -LiteralPath $orphan -Force -ErrorAction SilentlyContinue
Check 'error_no_manifest' ($r.Code -ne 0 -and $r.Out -match 'no Claspfile found') "code=$($r.Code) out=$($r.Out)"

Write-Host ""
Write-Host ("{0} / {1} passed" -f $script:passed, $script:total) -ForegroundColor Cyan
if ($script:passed -ne $script:total) { exit 1 }
