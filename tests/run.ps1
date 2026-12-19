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

$r = Invoke-Tool $root @('--version')
Check 'version' ($r.Code -eq 0 -and $r.Out -match '0\.1\.0-m1') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $root @('--help')
Check 'help' ($r.Code -eq 0 -and $r.Out -match '--list' -and $r.Out -match '--file') "code=$($r.Code)"

# Real project manifests from the workspace.
$easedit = Join-Path (Split-Path -Parent $root) 'Easedit'
if (Test-Path (Join-Path $easedit 'Claspfile')) {
    $r = Invoke-Tool $easedit @('--list')
    Check 'easedit_list_package' ($r.Code -eq 0 -and $r.Out -match '\[package\]' -and $r.Out -match 'name = easedit' -and $r.Out -match 'prebuild: prepare') "code=$($r.Code) out=$($r.Out)"
    Check 'easedit_list_tasks' ($r.Out -match 'prepare\s+task' -and $r.Out -match 'test\s+task' -and $r.Out -match 'tools/prepare\.ps1') "out=$($r.Out)"
    Check 'easedit_list_vars' ($r.Out -match 'dev_root = \$\{env:DEV_EVENS' -and $r.Out -match 'lua_root =') "out=$($r.Out)"
}

$one = 'D:\ACM\__clasp\_1'
if (Test-Path (Join-Path $one 'Claspfile')) {
    $r = Invoke-Tool $one @('--list')
    Check 'one_list' ($r.Code -eq 0 -and $r.Out -match 'name = _1' -and $r.Out -match 'run\s+task' -and $r.Out -match 'bin\\_1\.exe') "code=$($r.Code) out=$($r.Out)"
}

# Full-fixture: sections, multiline arrays, argv run, rule, includes, comments.
$d = Join-Path $work 'full'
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
deps = ["all"]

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
Check 'fixture_multiline_arrays' ($r.Out -match 'inputs: src/foo\.c, include/foo\.h' -and $r.Out -match 'outputs: \$\{out\}/foo\.o' -and $r.Out -match 'order_only: prepare') "out=$($r.Out)"
Check 'fixture_argv_recipe' ($r.Out -match 'argv: clang, -c, src/a\.c, -o, build/a\.o') "out=$($r.Out)"
Check 'fixture_nodes' ($r.Out -match 'obj\s+target\s+compile object' -and $r.Out -match 'all\s+task\s+build all' -and $r.Out -match 'deps: obj' -and $r.Out -match 'objarg\s+target\s+argv recipe') "out=$($r.Out)"
Check 'fixture_rules' ($r.Out -match 'rules:' -and $r.Out -match '%\.o\s+pattern pattern object' -and $r.Out -match 'inputs: %\.c, common\.h' -and $r.Out -match '%\.gen\s+pattern' -and $r.Out -match 'argv: gen, \$<, \$@') "out=$($r.Out)"
Check 'fixture_includes_and_default' ($r.Out -match 'includes:' -and $r.Out -match 'shared\.clasp' -and $r.Out -match 'more\.clasp' -and $r.Out -match 'default: all, test') "out=$($r.Out)"
Check 'fixture_vars' ($r.Out -match '\[vars\]' -and $r.Out -match 'greeting = hello world' -and $r.Out -match 'out = build') "out=$($r.Out)"

# Upward search from a nested directory.
$sub = Join-Path $d 'deep/sub'
New-Item -ItemType Directory -Force -Path $sub | Out-Null
$r = Invoke-Tool $sub @('--list')
Check 'upward_search' ($r.Code -eq 0 -and $r.Out -match 'name = demo') "code=$($r.Code) out=$($r.Out)"

# -C and -f.
$r = Invoke-Tool $root @('-C', $d, '--list')
Check 'dash_C' ($r.Code -eq 0 -and $r.Out -match 'name = demo') "code=$($r.Code) out=$($r.Out)"
$r = Invoke-Tool $root @('-f', (Join-Path $d 'Claspfile'), '--list')
Check 'dash_f' ($r.Code -eq 0 -and $r.Out -match 'name = demo') "code=$($r.Code) out=$($r.Out)"

# Error diagnostics.
$bad = Join-Path $work 'bad-section'
Write-Text (Join-Path $bad 'Claspfile') "[bogus]`nx = 1`n"
$r = Invoke-Tool $bad @('--list')
Check 'error_unknown_section' ($r.Code -ne 0 -and $r.Out -match 'unknown section') "code=$($r.Code) out=$($r.Out)"

$bad = Join-Path $work 'bad-key'
Write-Text (Join-Path $bad 'Claspfile') "[task.a]`nwat = 1`n"
$r = Invoke-Tool $bad @('--list')
Check 'error_unknown_key' ($r.Code -ne 0 -and $r.Out -match 'unknown task/target key') "code=$($r.Code) out=$($r.Out)"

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
