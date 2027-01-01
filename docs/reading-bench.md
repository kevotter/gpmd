# M0.1 / M0.3 · 阅读样例与 Rust 基准

[开发清单](native-workspace-todo.md)的离线开发工具。用同一批合成资料测阅读和编辑的几个阶段，不需要 GPUI、桌面环境、Node.js 或两款程序的用户数据。**不是 Windows 整机对照，也不是保存安全测试。**

## 复现

在 **gpmd 仓库根目录**执行。以下命令适用于终端和 PowerShell。需要 Rust 工具链及本地已有的 [5 个锁定依赖](../tools/reading-bench/Cargo.lock)；`--frozen` 即 `--locked --offline`，缺包时直接失败。工具有独立的 manifest 和锁文件，不改应用的依赖或发布参数。

```sh
cargo run --frozen --manifest-path tools/reading-bench/Cargo.toml --target-dir target/reading-bench --release
cargo run --frozen --manifest-path tools/reading-bench/Cargo.toml --target-dir target/reading-bench --profile speed
```

- `release` 为 `opt-level = "s"`，`speed` 只改为 `3`。两者均用 thin LTO、单 codegen unit、strip 和 panic abort。输出包含平台、当前基准可执行文件的字节数及各阶段的中位数和最慢值。
- 只生成样例：在第一条命令末尾加 `-- --fixtures-only`。每次新建 `target/reading-bench/fixtures-<序号>/`，以输出的 `fixtures:` 为准。只写新文件，不接收外部笔记路径，不复用或覆盖上次的样例。手工验收时复制整个样例目录（含 `assets/`），两款程序各用一份。每份约 4.5 MiB，结束后可清理不再使用的副本。
- 复测时记录版本、`rustc -Vv`、CPU、文件系统和电源模式。先编好两份，在相近负载下调换顺序重跑；不要同时跑两个基准。Cargo 产物置于已忽略的 `target/reading-bench/`；若系统临时盘紧张，先在此目录下创建 `tmp`，把当前会话的 `TMPDIR`（Windows 为 `TEMP`、`TMP`）指向该目录的完整路径。

```sh
cargo test --frozen --manifest-path tools/reading-bench/Cargo.toml --target-dir target/reading-bench
cargo clippy --frozen --manifest-path tools/reading-bench/Cargo.toml --target-dir target/reading-bench --all-targets -- -D warnings
```

## 固定样例

[生成器](../tools/reading-bench/src/fixtures.rs)按 UTF-8 **字节**填充，保留尾部空格、换行和末尾检索标记 `TIM1_CCR4`。前三份与 Pi Web Markdown `scripts/reading-fixtures.mjs` 生成物已逐字节比较一致，测试固定了字节数和内容指纹。第四份是模拟技术笔记，不是实测记录或用户笔记。

| 文件 | 磁盘字节 | 块 / 标题 | 内容 |
| --- | ---: | ---: | --- |
| `01-note.md` | 102400 | 1884 / 378 | 100 KiB，中文短段落、列表 |
| `02-report.md` | 1048576 | 1920 / 960 | 1 MiB，长中文段落、多级标题、引用 |
| `03-mixed.md` | 3145728 | 8680 / 2894 | 3 MiB，C 代码与寄存器表格 |
| `04-scope.md` | 40142 | 28 / 5 | UTF-8 BOM + CRLF，中文 PWM 采样记录、C、行内和块公式、513 行表格、相对图片 |
| `assets/waveform.bmp` | 384054 | — | 640 × 200 合成示波器波形，非真实截图；图片不计入 Markdown 字节数 |

## 计时范围

[基准入口](../tools/reading-bench/src/main.rs)对每份样例完整预热 1 轮，再测 7 轮。单线程用 `Instant` 计时，`black_box` 保留结果，返回值销毁与结构校验不计时。每列单独取中位数，不能相加当作打开耗时。

| 阶段 | 计入 | 边界 |
| --- | --- | --- |
| `read_utf8` | `std::fs::read_to_string` 打开、分配、读取、UTF-8 校验 | 刚生成的文件，按热读看；不是冷盘或 `vault::read`，不含文件身份检查、摘要等。去 BOM 和 CRLF 转 LF 在计时外。 |
| `parse_with_lines` | [真实解析器](../src/markdown.rs)和每块原文起始行号 | 一次遍历的联合成本，含标题 ID；不是另扫一次行号。 |
| `outline` | 标题文本、块索引与锚点映射 | [构建脚本](../tools/reading-bench/build.rs)从 [app.rs](../src/app.rs) 提取 `OutlineEntry` 和 `build_outline` 编译，不复制算法。若这两项的声明或顶格结束花括号改变，需同步提取规则。 |
| `estimate_height` | `Document::estimate_mean_block_height(16.0, 880.0)` | 只估算，不排版、不解码图片、不栅格化公式。 |
| `buffer_init` | 复制规范化文本并调用 [Buffer::new](../src/note_input/buffer.rs)，含分段和 UTF-16 索引 | 不创建 GPUI 输入控件。 |
| `insert100_*` | 文首、字节中点向前取 UTF-8 边界、文末，各连续调用 `Buffer::insert` 100 次，每次键入一个“中” | 三个位置分别用新缓冲区，建缓冲区和定位不计时。计入扩容、后缀移动、索引维护和输入历史；不是一次粘贴，也不是 IME 或每字上屏延迟。 |

## 热切换：带文件校验的复用对照

桌面依赖可用时，先用上面的 `--fixtures-only` 生成样例，将环境变量 `GPMD_READING_FIXTURES` 指向生成目录。运行 `cargo test --frozen --bin mdview-workspace benchmark_verified_reopen -- --ignored --nocapture`。测试对每份样例预热一次，交错执行 5 轮完整解析和 5 轮校验复用，检查 `Arc` 身份后报告中位数。两组都重新创建文件监听、受保护读取、计算内容摘要、检查草稿；命中时复用文档、大纲、标题锚点和原文行号，按当前字体与栏宽重算高度估计。

Linux x86_64 开发构建（未优化），样例位于 NFS4 挂载，单位 ms：

| 样例 | 未复用 | 校验后复用 | 缓存估算字节 |
| --- | ---: | ---: | ---: |
| 01 | 11.87 | 7.79 | 504721 |
| 02 | 80.43 | 66.81 | 2567564 |
| 03 | 484.35 | 188.31 | 22399520 |
| 04 | 8.56 | 4.02 | 408192 |

这是同一开发构建的后台打开路径，不含 GPUI 交接、排版与绘制，不与下面的独立优化构建直接对比。缓存上限为 3 项及估算 48 MiB，包含正文、虚拟块、表格、行号与大纲，不是整个进程的内存上限。关闭或淘汰标签时释放相应条目；草稿和显式重新加载不使用缓存。

## 本次基线

Linux x86_64，Core i5-8259U，rustc 1.99.1，工作树位于挂载文件系统。仅使用隔离的离线依赖副本。以下为先 `s` 后 `3` 的一轮结果，单位 **ms，各阶段中位数**。插入列为每批 100 字的总耗时。

| 样例 | 优化 | 热读 | 解析+行号 | 大纲 | 高度 | 缓冲区 | 文首 | 中间 | 文末 |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 01 | s | 1.054 | 2.249 | 0.071 | 0.166 | 0.385 | 1.218 | 0.641 | 0.103 |
| 01 | 3 | 1.044 | 1.889 | 0.069 | 0.139 | 0.341 | 1.122 | 0.596 | 0.096 |
| 02 | s | 1.864 | 3.090 | 0.091 | 0.597 | 1.336 | 3.119 | 1.835 | 0.077 |
| 02 | 3 | 1.865 | 2.838 | 0.088 | 0.591 | 1.255 | 3.151 | 1.772 | 0.076 |
| 03 | s | 1.418 | 57.230 | 0.682 | 0.189 | 4.696 | 40.595 | 14.616 | 0.427 |
| 03 | 3 | 1.371 | 50.995 | 0.751 | 0.193 | 4.505 | 38.208 | 12.285 | 0.440 |
| 04 | s | 0.732 | 0.764 | 0.0012 | 0.0007 | 0.050 | 0.153 | 0.089 | 0.040 |
| 04 | 3 | 0.659 | 0.654 | 0.0012 | 0.0008 | 0.048 | 0.135 | 0.078 | 0.037 |

`03-mixed.md` 解析中位数在 `3` 下缩短约 11%，最慢值 `s` / `3` 为 70.59 / 53.33 ms；文首插入虽中位数缩短，最慢值却为 41.69 / 46.15 ms。反序复跑时，03 解析中位数为 56.57 / 49.67 ms，01 则为 1.03 / 1.30 ms，短样例的差异方向会变。缓存、调频、调度与挂载盘都可能影响结果，极短阶段不宜按小数位推断收益。

**基准程序**从 811944 增至 892344 字节（约 +9.9%），不代表桌面发布包大小。暂不调整发布配置。仍需在同一台 Windows 机器上对比正式程序的体积、冷启动、首次可读和可编辑、滚动、输入到显示、预览刷新及资源占用；真实脱敏笔记和波形截图也需另行用副本验收。
