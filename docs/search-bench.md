# M5.3 · 离线笔记库搜索基准

[开发清单](native-workspace-todo.md)的阶段实验。测 [catalog](../src/catalog.rs) 的真实目录扫描及纯文本匹配，不启动 GPUI，不建立索引。**合成库不能替代实际规模的脱敏库或 Windows 实测。**

## 复现

在 gpmd 根目录用 Bash 执行。需要本地已有 Rust 工具链和锁定的相关依赖。独立测试包使用应用锁文件的副本；第一次离线裁剪副本，之后用 `--frozen`。编译产物、临时笔记都在新建的 `target/` 子目录内，不接收用户库路径。

```sh
(
set -eu
mkdir -p target
work=$(mktemp -d "$PWD/target/m53.XXXXXX")
printf 'work: %s\n' "$work"
cp Cargo.lock src/catalog.rs "$work/"
cd "$work"
mkdir t
export TMPDIR="$PWD/t" CARGO_TARGET_DIR="$PWD/build" CARGO_NET_OFFLINE=true
printf '%s\n' '[workspace]
[package]
name="gpmd-catalog-bench"
version="0.0.0"
edition="2021"
[lib]
path="lib.rs"
[dependencies]
percent-encoding="2.3"
pulldown-cmark={version="0.13",default-features=false}
[target."cfg(unix)".dependencies]
libc="0.2"
[dev-dependencies]
tempfile="3.27"
[profile.release]
opt-level="s"
lto="thin"
codegen-units=1
strip=true' > Cargo.toml
printf '%s\n' '#[cfg(unix)]
#[path="../../src/file_flags.rs"] pub mod file_flags;
#[path="../../src/markdown.rs"] pub mod markdown;
pub mod catalog;' > lib.rs
cargo test --manifest-path Cargo.toml --offline --lib catalog::
cargo clippy --manifest-path Cargo.toml --frozen --all-targets -- -D warnings
cargo test --manifest-path Cargo.toml --frozen --release --lib catalog::tests::synthetic_library_benchmark -- --exact --ignored --nocapture
)
```

- `Vault` 每轮程序新建临时库，退出测试时删除；结束后可清理输出的 `work` 目录。Unix 单测会绑定本地 socket，若路径超长请改用较短的工作树路径。Windows 复测应把 `TEMP`、`TMP` 也指向隔离目录。
- 复现下方 512 篇的早期基准时，使用 `da877ba` 的 `src/catalog.rs`。仅在 **临时目录里的 `catalog.rs` 副本**去掉 `text_hits` 开头的 `if folded.is_none() && !may_contain_literal(...)` 返回块及 `FoldedPattern::find` 中 `if matched == 0 && c.is_ascii() ...` 跳过块，保持基准和其他代码一致。交换顺序再测。不是两版应用二进制的对照。
- 当前代码默认仍为 512 篇。需要下方 4096 篇压力测试时，仅在基准命令前加 `GPMD_LARGE_CATALOG=1`，每次需要约 120 MiB 临时库空间（另计编译产物）。要比较新预筛与上一个版本，保持合成库生成逻辑不变，仅在临时副本中将 `text_hits` 的 `Some(pattern) => match &mut pattern.ascii_probe { … }` 分支替换为 `Some(_) => true,`。完整对照也可用 `75f7e59` 的匹配实现配合当前的 `synthetic_library_benchmark`。

## 测量口径

- 16 个子目录，每目录 32 篇技术笔记（共 14,277,246 字节），另有 `manual.md`。重复的中英短行、C、表格，约三分之一带 BOM + CRLF。少数笔记末尾放检索标记、标签或链接。除忽略大小写的寄存器查询命中 64 行外，其余完整查询各命中 32 项；断言无跳过、无截断，不会碰到 200 项上限提前结束。
- 每项预热一次，计时 5 次，报告中位数和最慢值。完整扫描从调用 `search_with_text_case` 到返回，含目录遍历、必要的打开与校验、匹配、摘要、排序，不计造库、清理、断言和界面。文件名不读正文。`in-memory miss` 单独对同一份无命中的 LF 正文执行 `text_hits` 512 次，复用已编译的模式；不代表磁盘吞吐，不与扫描耗时相加。
- 取消：另一个线程休眠 5 ms 后置位，计置位前的时间戳到忽略大小写的 `TIM1_CCR4` 扫描返回 `Interrupted`，不含休眠。未固定中断位置；受调度和在途 I/O 影响，不是延迟上界。若计时线程被延误至扫描完成，断言会失败，应检查负载后复测。

## 4096 篇压力测试

Linux x86_64、相同 release 配置，128 个子目录、114,192,110 字节，另加 `manual.md`。固定命中数，避免提前截断。`TIM1_CCR4` 忽略大小写命中 64 行；每项预热再测 5 次。分别使用本机 tmpfs 和 NFS4，交换顺序复跑。对照使用 `75f7e59` 的匹配实现。下表中每格为正序 / 反序的中位数，单位 ms。

| 忽略大小写 | 对照 | 新预筛 |
| --- | ---: | ---: |
| tmpfs 完整扫描 | 872.7 / 880.3 | 364.5 / 360.1 |
| NFS4 完整扫描 | 1061.3 / 1077.9 | 455.2 / 458.8 |
| 纯匹配未命中（tmpfs 轮） | 654.1 / 647.8 | 118.5 / 118.5 |

只对纯 ASCII 查询使用可复用的 16 KiB 临时字符串，查找小写形式。遇到潜在命中、超长行、`İ` 或 `K` 仍用原始逐行 Unicode 匹配和偏移；单测穷举 Rust 全部非 ASCII 标量，防止工具链升级引入遗漏。包含非 ASCII 的查询仍走原匹配器。每批检查取消；取消耗时受调度与 I/O 影响，本轮仍无稳定改善。高命中密度可能增加一次预筛，未据此引入持久索引。

另在 Linux 原生窗口用 512 份较小测试笔记验证：`Aa` 开启时命中一处，关闭后同时显示大小写两处。点击第二条后打开对应文件的第 35 行，保留小写拼写。`kelvi` 能命中 `KELVİN`，`kelvin` 不跨过 `İ` 展开产生的组合点。512 份测试笔记的摘要均未改变。

## Linux 阶段结果

x86_64、Core i5-8259U、rustc 1.99.1，NFS4 工作树，隔离 release 测试包。下表前两列为先对照后优化的一轮，末列为反序复跑；除取消外均为 **ms**。

| 项目 | 对照 中位 / 最慢 | 优化 中位 / 最慢 | 反序中位 对照 → 优化 |
| --- | ---: | ---: | ---: |
| 文件名 `scope` | 3.84 / 4.59 | 3.36 / 3.70 | 3.18 → 3.04 |
| 正文 `过流` | 138.9 / 152.5 | 118.8 / 135.5 | 141.1 → 120.1 |
| 正文 `TIM1_CCR4` | 138.2 / 151.0 | 107.2 / 136.8 | 146.1 → 127.6 |
| 同上，忽略大小写 | 178.8 / 186.1 | 139.5 / 211.2 | 185.6 → 165.8 |
| 标签 `#motor` | 53.0 / 54.0 | 54.5 / 59.1 | 54.9 → 79.3 |
| `manual.md` 反向链接 | 53.0 / 54.6 | 52.9 / 63.5 | 54.8 → 81.5 |
| 取消（µs） | 40.9 / 84.0 | 19.8 / 62.8 | 11.2 → 48.9 |
| 纯匹配未命中 `过流` | 42.78 / 48.75 | 1.34 / 1.39 | 42.93 → 1.22 |
| 纯匹配未命中 `TIM1_CCR4` | 48.21 / 49.14 | 1.34 / 1.45 | 48.93 → 1.24 |
| 同上，忽略大小写 | 121.4 / 122.6 | 107.2 / 114.2 | 120.9 → 88.4 |

保留两处正文优化：区分大小写时按至多 16 KiB 预筛，跳过确定无命中的笔记；仅在 LF 处分批，可能命中或遇到超长行仍按原行匹配。忽略大小写时仅在没有待匹配前缀且 ASCII 字符不可能起始匹配时跳过折叠，保留非 ASCII 小写展开与原文偏移。未改文件读取、过滤、上限或结果排序。

短行、稀疏命中的合成资料有利于预筛；存在命中时可能额外扫描，不能外推到高命中率、超长行、冷盘或大型真实库。挂载盘波动明显，未改动的标签和反链也有大幅变化；另一次单独复核上述命令，优化版 `过流` 完整扫描中位数达到 190.7 ms，纯匹配未命中仅 1.68 ms。不能据此承诺整库加速比例，忽略大小写的最慢值并非总是更好，取消时延无稳定改善。仍需在 Windows 本地盘用脱敏副本复查，区分重复 I/O、解析和界面开销，再决定是否需要其他措施。
