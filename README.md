# claspmake (clasp implementation)

用 clasp 重写 [claspmake](../claspmake/README.md) 的自举项目。目标：同一套 Claspfile 语义和
53 项黑盒测试，先在 Windows 跑通，再在 Linux CI 用 clasp 版替换 C++ 参考实现。

## 当前状态：M1（清单解析器 + 数据模型）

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

尚未实现（后续里程碑）：

- M2：变量展开（`${...}`/`${os}`/`${exe_ext}`）、`[package]` 隐式 `build` 目标、
  依赖图/环检测、mtime 增量、recipe 执行（shell + argv）、clean、`-n/-B/-s/-k/--var`/`--list` 兼容；
- M3：模式规则、自动变量、order-only、include 合并、`[package]` 预/后构建，跑通 C++ 版
  **53 / 53** 黑盒测试；
- M4：Linux CI 用 clasp 版重跑 53 项并实际构建 Easedit / `_1`，双轨后切换默认实现。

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

当前 M1 测试 **22 / 22** 通过（版本/帮助、Easedit、`_1`、完整 fixture、多行数组、argv、
rule、include、向上查找、`-C`/`-f`、错误路径）。

## 文件

```text
main.clsp           CLI 入口 + 向上查找 Claspfile
src/model.clsp      CpVar/CpNode/CpRule/CpInclude/CpManifest
src/util.clsp       字符串 trim/unquote/parse_array/路径/括号扫描
src/parser.clsp     Claspfile 逐行解析
src/list.clsp       --list 输出
Claspfile           bootstrap 任务（build/test）
build.ps1 / build-linux.sh
tests/run.ps1       M1 回归（22 项）
```

设计沿用 C++ 版：普通 class/vec/String，C ABI OS 层只用 `std/os.clsp` 的平面函数，
不扩 clasp 语法。
