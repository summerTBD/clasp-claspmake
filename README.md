# claspmake (clasp implementation)

[![linux](https://github.com/summerTBD/clasp-claspmake/actions/workflows/linux.yml/badge.svg)](https://github.com/summerTBD/clasp-claspmake/actions/workflows/linux.yml)
[![windows](https://github.com/summerTBD/clasp-claspmake/actions/workflows/windows.yml/badge.svg)](https://github.com/summerTBD/clasp-claspmake/actions/workflows/windows.yml)

用 clasp 重写 [claspmake](../claspmake/README.md) 的自举项目。目标：同一套 Claspfile 语义和
53 项黑盒测试，先在 Windows 跑通，再在 Linux CI 用 clasp 版替换 C++ 参考实现。

## 当前状态：M4（Windows + Linux CI 均通过，已可替代 C++ 参考实现）

已完成：

- `Claspfile` 逐行解析：整行 `#` / `//` 注释、`key = value`、单/多行数组、引号、数组内转义；
- section：顶层 `include = [...]`、`[include] files`、`[vars]`、`[build] default`、
  `[package]/[project]`、`[task.NAME]`、`[target.NAME]`、`[rule.PATTERN]`；
- 数据模型 `CpVar / CpNode / CpRule / CpInclude / CpManifest`，字段与 C++ 版 `Manifest`
  对齐（nodes/rules/includes/vars/default_goals，run 支持 shell 字符串或 argv 数组）；
- CLI：`--list`、`--version`、`--help`、`-f/--file`、`-C/--directory`；
- `--list` 输出 vars/package/targets/rules/includes/default；
- 错误诊断：未知 section/key、重复 `[package]`、未闭合数组、缺清单/文件、空名称等；
- 已实际读取并列出 Easedit 和 `_1` 的 Claspfile。

- M2 已完成：
  - 变量展开 `${name}` / `${env:NAME}` / `${env:NAME:-default}` / `${root}` / `${os}` /
    `${exe_ext}` / `$$`，优先级 `--var` > `[vars]` > 环境变量；
  - `[package]` 隐式 `build` 目标（默认输出 `<name><exe_ext>`、自动收集 `.clsp` 输入、
    prebuild 依赖、postbuild 只在真的构建后运行、`[task.run]`/`[task.test]` 自动先依赖 build）；
  - 依赖图解析、order-only 依赖、环检测、缺失依赖/未知 goal 报错；
  - mtime 增量、`-B`、`-n`、`-s`、`-k`、`--var`、`-f`、`-C`、多 goal；
  - recipe：shell 字符串（`@`/`-`/`+` 前缀、cm_system）与 argv 数组（cm_spawn）；
    自动创建 output 父目录并校验 output 存在；
  - 编译器发现：`CLASP` 环境变量/邻近目录/PATH；直接用 argv spawn 调 clasp；
  - 内置 clean fallback（package 输出、`package.ll`、所有 target outputs）。

- M3 已完成：
  - `[rule.PATTERN]` 模式规则：`%` 匹配与 stem 替换、按声明顺序找可行规则、
    递归链式生成（如 `%.out` ← `%.mid` ← `%.src`）、已有中间文件按 mtime 复查；
  - 自动变量 `$@ $< $^ $* $| $$`（shell 与 argv recipe 都支持，未知 `$...` 留给 shell）；
  - 自动变量顺序：显式 target 的 `inputs` 在前、依赖目标 output/名字在后；pattern 节点按规则 inputs；
  - include 合并：顶层 `include` / `[include] files` 相对当前清单目录解析、变量/--var 展开、
    递归加载、绝对路径去重、CLI `--var` 覆盖 include 中的同名变量；
  - pattern 目标也可作为 CLI goal 现场实例化；解析/依赖错误文案对齐 C++ 版；
  - `--version` 输出 `claspmake 0.3.0`，可直接用 C++ 版的黑盒测试套件验收。

- M4 已完成：
  - 公开仓库 `https://github.com/summerTBD/clasp-claspmake`，Linux（Ubuntu 24.04）和
    Windows（windows-2022）两个 CI 工作流都会 checkout `summerTBD/clasp`、构建 `clasp`
    和 clasp 版 claspmake，然后运行自有回归和 53 项兼容回归；
  - Linux CI：自有测试 **44 / 44**（依赖本地 Easedit/`_1` 的 4 项在 CI 自动跳过）、
    兼容测试 **53 / 53** 全过；Windows CI 同样 **44 / 44** + **53 / 53**；
  - Windows 实机构建：clasp 版 claspmake 实际构建并测试 Easedit（43 / 43）
    和 `_1`（输出 16）；
  - 已把 clasp 版二进制安装到 `clasp/claspmake.exe` 作为 `clasp make` 默认转发目标，
    C++ 版 `claspmake/claspmake.exe` 保留作回退。

## 构建与测试

Windows（用 C++ 版 claspmake 做 bootstrap）：

```powershell
cd D:\_project\ClaspLanguage\claspmake_clsp
D:\_project\ClaspLanguage\clasp\clasp.exe make test   # build.ps1 + tests/run.ps1
```

Linux/macOS（需要已构建的 `clasp` 和 clang）：

```sh
CLASP_ROOT=../clasp sh build-linux.sh
pwsh -NoProfile -File tests/run.ps1
```

运行：

```powershell
.\bin\claspmake.exe --list
.\bin\claspmake.exe -C ..\Easedit --list
```

当前两套测试均通过：

- C++ 版兼容黑盒套件（`..\claspmake\tests\run.ps1 -Exe bin\claspmake.exe`）：**53 / 53**；
- `claspmake_clsp` 自有回归（`tests/run.ps1`）：**48 / 48**。

## 文件

```text
main.clsp           CLI 入口 + 向上查找 Claspfile
src/model.clsp      CpVar/CpNode/CpRule/CpInclude/CpManifest
src/util.clsp       字符串 trim/unquote/parse_array/路径/括号扫描
src/parser.clsp     Claspfile 逐行解析
src/expand.clsp     变量展开与 link 拼接
src/graph.clsp      package 目标、依赖图解析、clean、编译器查找
src/include.clsp    include 递归合并
src/pattern.clsp    模式规则实例化 + 自动变量
src/build.clsp      CpOptions、recipe 执行、DFS 构建引擎
src/list.clsp       --list 输出
Claspfile           bootstrap 任务（build/test）
build.ps1 / build-linux.sh
tests/run.ps1       自有回归（48 项）；另用 ..\claspmake\tests\run.ps1 -Exe 跑兼容 53 项
```

设计沿用 C++ 版：普通 class/vec/String，C ABI OS 层只用 `std/os.clsp` 的平面函数，
不扩 clasp 语法。
