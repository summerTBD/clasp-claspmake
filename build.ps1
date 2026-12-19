# Build the clasp-based claspmake M1 on Windows.
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$claspRoot = if ($env:CLASP_ROOT) { $env:CLASP_ROOT } else { Join-Path (Split-Path -Parent $root) 'clasp' }
$clasp = if ($env:CLASP) { $env:CLASP } else { Join-Path $claspRoot 'clasp.exe' }
$clang = if ($env:CLASP_CLANG) { $env:CLASP_CLANG }
         else { 'E:\Dev_Evens\_LLVM\clang+llvm-23.1.7-x86_64-pc-windows-msvc\bin\clang.exe' }
if (-not (Test-Path $clang)) { $clang = 'clang' }
$work = Join-Path $root 'work'
$bin = Join-Path $root 'bin'
New-Item -ItemType Directory -Force -Path $work, $bin | Out-Null
$osObj = Join-Path $work 'os.obj'
& $clang -std=c11 -O2 -c (Join-Path $claspRoot 'std\os.c') -o $osObj
if ($LASTEXITCODE -ne 0) { throw 'os.c compile failed' }
$env:CLASP_CLANG = $clang
$out = Join-Path $bin 'claspmake.exe'
& $clasp $root --link $osObj -o $out
if ($LASTEXITCODE -ne 0) { throw 'clasp compile failed' }
Write-Host "built $out"
