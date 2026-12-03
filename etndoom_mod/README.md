# ETNDOOM Mod / 开发入口

ETNDOOM 将 Crispy Doom 单人运行时接入 Enter The Nyangeon。`0.1.0` 为完整单人内核入口 `etndoom_m1`；`0.2.x` 系列提供独立的俯视试玩与 demo 对照入口 `etndoom_m2`，当前版本为 **0.2.3**。桥接与内核保持 **ABI 2**，当前俯视照明构建使用表现协议 **2** 和 demo 结果协议 **1**，目标平台为 **Windows x64**。

`0.1.0` 已实现新游戏、当前图重开、死亡重生、流程确认、暂停、8 个存档槽及 SDL_mixer/OPL 音频，已通过 fork 本体的迁移兼容检查。原内核范围已于 2026-11-26 经用户确认人工通过并收尾；后续扩展与俯视目标的验收分别记录，当前构建用于本地验证，不代表已完成正式组合分发。

## Versioning / 版本命名

协作说明、任务规划、界面文案与今后提交信息统一使用版本号：原阶段编号 `Mn`（n ≥ 1）对应版本目标 `0.n.0`。`0.X.0` 仅作通用写法；具体目标使用数字，整个补丁系列写作 `0.n.x`。

| 版本目标 | 范围 | 当前状态 |
| --- | --- | --- |
| `0.1.0` | 完整单人内核移植 | 原内核范围已人工验收；独立入口的 manifest 版本为 `0.1.0` |
| `0.2.0` | 俯视表现与操作接入 | 当前构建为 `0.2.3`；完整目标验收仍在推进 |
| `0.3.0` | ETN 特色与产品增量 | 后续规划 |
| `0.4.0` | 扩大验证与交付 | 后续规划 |

`0.2.0` 表示版本目标/系列基线，`0.2.3` 表示该系列内的具体补丁版本；不得为统一称呼把已有版本回退到 `0.2.0`。版本目标名称及 manifest 版本都不单独代表全部验收门槛已经完成。这里的版本号属于 ETNDOOM Mod，与宿主 ETN 的 `0.5.x`、内核 ABI 和表现/demo 协议版本分别管理。

**兼容标识继续沿用原值。** `m1/`、`m2/`、`build_m1.py`、`build_m2.py`、`etndoom_m1`、`etndoom_m2` 及 `--etndoom=m1` / `--etndoom=m2`、`--m1-*`、`--m2-*` 分别对应 `0.1.0` 与 `0.2.x` 入口；代码符号、日志协议标记、存档路径/格式及历史文件名不因称呼调整而改写。命令示例中的这些值必须按原样使用。Doom 地图编号（如 `E1M1`、地图范围 `M1–M9`）及上游项目自己的任务编号也不属于版本号。

已存在的 Git 提交信息保留原文。新提交使用功能名作为 scope，并在需要时写明版本，例如 `feat(rendering): 完善 0.2.3 探索遮蔽`，不再使用阶段编号 scope。未跟踪的知识库以现行版本约定为准，旧记录中的阶段称呼按上述映射理解，保留日期、用户原话、证据路径和当时状态；历史工作包/验收编号只作追溯，不推导为补丁版本。

## Requirements / 构建环境

在仓库根目录执行下方命令。建议使用 Python 3.12 或更新版本；构建脚本使用 `tarfile` 的安全解包过滤器。准备以下工具：

- Godot 4.7.2 Windows x64；构建脚本可用 `--godot` 指定实际可执行文件。
- MinGW-W64 x64 GCC、CMake、Ninja，确保 `gcc`、`cmake`、`ninja` 可从 `PATH` 调用。既有验证组合为 GCC 16.2.0、CMake 4.4.2、Ninja 1.13.2，使用 Windows UCRT。
- SDL2 2.32.10 的 MinGW 开发包：从 [SDL 官方下载地址](https://www.libsdl.org/release/SDL2-devel-2.32.10-mingw.tar.gz) 获取，保存为 `etndoom_mod/native/downloads/SDL2-devel-2.32.10-mingw.tar.gz`，无需手动解包。构建脚本校验固定 SHA-256。

固定依赖、哈希与许可证见 [vendor/dependencies.json](vendor/dependencies.json)。仓库已包含 Crispy Doom 固定源码包、SDL2_mixer 2.8.1 开发包和对应许可证；`vendor/` 中这些文件是构建输入，不是可删除的缓存。

## Resources / 本地游戏资源

自制地图放在 `etndoom_mod/wad/`，包括 `MAP01.wad`、瞄准测试用的 `MouseTest.wad` 和照明测试用的 `LightTest.wad`。其它 WAD 由使用者自行准备，统一放入以下被 Git 忽略的目录；构建 ZIP 不包含 WAD：

```text
etndoom_mod/wad/
├── MAP01.wad
├── MouseTest.wad
├── LightTest.wad
└── Third Party WAD/
    ├── DOOM2.WAD
    ├── doom.wad
    └── dss/
        ├── DSS.wad
        ├── DSS.deh
        └── DSS.txt
```

| 资源参数 | 所需文件 | 用途 |
| --- | --- | --- |
| `fixture` | `Third Party WAD/DOOM2.WAD` + `MAP01.wad` | 自制 MAP01；默认资源配置 |
| `mousetest`（仅 `0.2.x`） | `Third Party WAD/DOOM2.WAD` + `MouseTest.wad` | 鼠标指向专项 MAP01，随仓库保存但不打入 Mod ZIP |
| `lighttest`（仅 `0.2.x`） | `Third Party WAD/DOOM2.WAD` + `LightTest.wad` | 照明专项 MAP01，涵盖亮度梯度、墙面方向、动态灯光与灯带 |
| `doom2` | `Third Party WAD/DOOM2.WAD` | 原版 Doom II |
| `doom` | `Third Party WAD/doom.wad` | The Ultimate Doom |
| `dss` | `Third Party WAD/doom.wad` + `Third Party WAD/dss/DSS.wad` | Doom + DSS；DSS 替换 E2/E4 地图 |


**当前资源路径仍写在源码中，尚无通用资源选择配置。** `m1/session.gd` 中的 `IWAD`、`PWAD`、`DOOM`、`DSS` 默认以 `E:/Enter-The-Nyangeon-ETNDoom/etndoom_mod/wad/` 为根。若克隆到其他目录，先按实际位置修改这些常量，再构建 Mod。第三方资源常量指向 `Third Party WAD/`，自制 `PWAD` 仍指向原来的 `MAP01.wad`。移动资源或修改常量后，须重新打包并安装新 ZIP，既有 PCK 不会自动更新路径。

## Build / 构建 0.1.0

```powershell
py -3 etndoom_mod/build_native.py
py -3 etndoom_mod/build_m1.py --godot 'D:/Creating/Godot/Godot_v4.7.2-stable_win64_console.exe'
```

将示例 Godot 路径改为本机实际路径。第一条命令构建 ABI 2 单人内核（供 `0.1.0` 与 `0.2.x` 共用）并准备依赖 DLL；如还需独立参考程序，可改用 `py -3 etndoom_mod/build_native.py --all`。`--jobs` 调整原生构建并行数，默认 8。

默认产物为 `etndoom_mod/build/m1/etndoom_m1.zip`，包含 PCK、原生桥接、内核、SDL2/SDL2_mixer DLL 及许可证。`build_m1.py` 还支持 `--output` 和 `--native-dir`；实际构建身份与文件哈希记录在输出目录的 `build_lock.json`，原生构建记录在 `native/build/build-lock.json`。

## Install and Run / 安装与运行

准备兼容的 ETN Windows x64 宿主；从本仓库构建或运行本体时，先阅读 [根 README](../README.md) 中的 Godot 环境和本地辅助插件说明。

1. 在游戏设置的 **MOD** 页导入生成的 `etndoom_m1.zip` 并启用。
2. 完整退出游戏，再带 `0.1.0` 入口参数启动。更新 Mod 后也需要完整退出再启动，以加载匹配的新原生库。
3. 例如，以下 PowerShell 命令运行 The Ultimate Doom；把示例可执行文件路径换成实际宿主路径：

   ```powershell
   & 'C:/Games/Enter The Nyangeon/Enter The Nyangeon.exe' -- --etndoom=m1 --m1-resource=doom
   ```

DSS 可使用 `--m1-resource=dss --m1-episode=2 --m1-map=1`；自制夹具可使用 `--m1-resource=fixture --m1-jump=on`。`--m1-skill` 接受 1–5；Doom/DSS 的关卡范围为 E1–E4、M1–M9。未指定 `--etndoom=m1` 时不会进入 `0.1.0` 入口。

操作：WASD 移动，左右方向键转向，Shift 跑步，Ctrl 或画面左键开火，E 使用，1–7 切换武器；开启跳跃时 Space 跳跃。Esc 暂停，F5 重开本图，Enter 重生/确认，F6/F7 保存/读取当前槽位，F10 返回 ETN，F9 再次进入。

## Repository / 入库范围与本地资料

正式 Mod 源码、构建脚本、接口头、固定依赖包及许可证、自制地图和测试用 PWAD 属于仓库内容。原生构建目录、解压源码、下载缓存、生成的 Mod 包与 Python 缓存由各级 `.gitignore` 排除。

`ETNDOOM/` 详细知识库、根目录 `AGENTS.md`、第三方 WAD、`etndoom_mod/demo/` 中的 LMP 与 `Demo.xlsx` 测试清单、`release/`、`.migration/` 及 ETNDOOM 本地测试脚本和证据仅本地保留，克隆仓库不会取得。demo 资产不随 Mod 包分发；`0.2.x` 已接入原生 demo 回归，`0.1.0` 入口未提供该功能。已有上游跟踪的 `tests/` 文件继续保留；本地 ETNDOOM 测试不属于公开构建流程的前置条件。

## Runtime Observation / 运行观察接口

`0.1.0` 的 framebuffer 画面使用 `session.command(cmd, false)` 的轻量步进结果，返回 `status`，保留世界代次、时钟、流程和请求完成信息；每 tic 不再生成实体与地图的完整 JSON 快照。35 Hz 模拟、软件绘图、音频更新和事件确认仍按原顺序执行。

`session.command(cmd)`、`session.step(count)` 默认仍返回完整 `snapshot`；显式 `session.snapshot()` 也保持原有数据格式。需要完整观察数据的消费者应自行控制读取频率，大地图的全量快照仍有明显成本。`step(count, false)` 只返回轻量状态，暂停时仍返回 `executed=0`。

轻量接口是 ABI 2 的追加导出 `m1_status`，对应 GDExtension 的 `status_json` / `step_status_core`；原有导出语义不变。必须重新构建内核和 `0.1.0` 包并配套安装，新桥接在创建会话前拒绝缺少该导出的旧内核。更新后使用新进程；存档绑定内核 DLL 内容哈希，不同内核构建的旧存档会被兼容性预检拒绝。

## 0.2.3 Preview / 0.2.3 俯视试玩与 demo 对照

`0.2.3` 已接入有界批量表现帧、原生 demo，以及内核 BSP 地面/墙面、动态高度/灯光/纹理、原生 sprite 实体和 Momoi 纯视觉镜像。WASD 按屏幕方向移动，鼠标按实际显示的地面、墙面或实体表面决定朝向，无可见交点时回退到玩家脚底高度平面；俯视区域使用中心热点十字指针。碰撞、战斗、拾取、机关与流程仍由原生内核执行，显示取点不代表命中保证。

画面同时保留 ETN 血量/额外血量/当前武器弹药和完整 DOOM 原生画面/HUD。ETN 控件采用本体样式的只读适配，血量以 100 为显示基准拆分，超出部分显示为额外血量；不写入本体 Stats 或触发本体死亡/拾取逻辑。原生画面保留护甲、钥匙及全弹药信息，也承接结算/结束流程。

默认构建：

```powershell
py -3 etndoom_mod/build_native.py
py -3 etndoom_mod/build_m2.py
```

产物为 `etndoom_mod/build/m2/etndoom_m2.zip`。为保留既有内核，可改用 `build_native.py --build-root etndoom_mod/build/m2_native`，并向 `build_m2.py` 传入 `--native-dir etndoom_mod/build/m2_native/build/bin`。原生源码始终来自固定 vendor；构建锁、包身份与许可证随现有流程保存。

从 MOD 页安装并启用 `0.2.3` 包，完整退出后启动，例如：

```powershell
& 'C:/Games/Enter The Nyangeon/Enter The Nyangeon.exe' -- --etndoom=m2 --m2-resource=doom --m2-demo='E:/Enter-The-Nyangeon-ETNDoom/etndoom_mod/demo/UltimateDoom/e1m1-029.lmp' --m2-mode=playdemo
```

将宿主和 LMP 路径改为实际文件。资源路径仍沿用前文 `m1/session.gd` 中的本地常量。`--m2-resource` 接受 `fixture/mousetest/lighttest/doom2/doom/dss`；demo 仅接受纯 `doom/doom2`，不叠加 PWAD。`--m2-mode` 为 `playdemo`（35 Hz 实时）或 `timedemo`（加速探针，每 tic 完整执行）；不指定 demo 时为可操作的 `live`，可用 `--m2-episode`、`--m2-map`、`--m2-skill` 选图，`--m2-jump=on` 开启原生跳跃（默认 off，demo 禁用）。`--m2-probe` 只准备接口，供本地测试脚本调用。

使用 `--etndoom=m2 --m2-resource=lighttest` 进入照明测试图，使用 `--m2-resource=mousetest` 进入瞄准测试图。两图均以 Doom II MAP01 启动，各自使用独立存档。自制 PWAD 路径配置在 `m2/session.gd`。

例如试玩 Doom E1M2：

```powershell
& 'C:/Games/Enter The Nyangeon/Enter The Nyangeon.exe' -- --etndoom=m2 --m2-resource=doom --m2-episode=1 --m2-map=2
```

操作：WASD 屏幕方向移动，Shift 跑步，鼠标朝向，左键或 Ctrl 开火，E 使用，1–7 切武器；开启跳跃时 Space 跳跃。Tab 切换跟随/俯瞰，F8 切换可读增强/自然遮挡，减号/等号按 10mu 调整跟随视野（640–1600mu）。Esc 暂停，Enter 重生/流程确认，F5 重开，F6/F7 保存/读取选定的 1–8 槽，F10 返回 ETN，F9 再入；工具栏可开始新游戏。失焦与 UI 接管会清输入，恢复焦点不会解除手动暂停。

可读增强借鉴 [isodoom](https://github.com/joepadmiraal/isodoom) 的局部剖切与主角照度思路：默认在玩家前方按 80mu 半径切开遮挡墙，保留脚底以上 32mu 墙脚、门与门楣；大于 24mu 的高差加窄边提示，存活主角最低亮度为 128/255。F8 切回自然深度对照，俯瞰显示完整墙面。只改变表现，不改内核碰撞、视线、战斗、灯光或 demo 命令。

俯视默认隐藏未探索区域及其中实体。探索从玩家位置向 360° 展开，闭门/实墙阻挡，门打开或窗口存在高度开口时可发现后方；已探索区域持续显示，F8 和 Tab 都保留遮蔽。发现以 sector 为单位，共用 sector 的分离区域可能一起显示；窗口算法不模拟眼高或原生攻击视线。适配来源固定为 IsoDoom `a61389758d296912eb224e37a7c0d53f4fa3f3a3`，`m2/exploration.gd` 遵循 GPL-2.0-or-later，归属与原始许可文本随 `0.2.x` ZIP 保留。

探索记忆与原生存档同时保存为 `.etns.exploration.json`，以完整原生存档 SHA-256 绑定。读档恢复对应历史，新局/重开清空探索。旧档或伴随文件缺失、损坏、身份不符时，会提示并按原生自动地图与当前位置重建；这是兼容回退，不能精确恢复此前 360° 探索历史。原生存档与探索文件并非跨文件原子事务，探索文件写失败不会取消已完成的原生保存。

俯视照明采用 RGB 真彩色乘色，保留 Momoi 自身美术；原生 Crispy framebuffer 继续使用有限色渲染。地面、墙面与普通实体读取同一表现帧的有效 `extralight`，每档增加 16 个 sector lightlevel 并限制在 0–255，遵从原生武器闪光开关；宿主不根据按键生成或计时枪口增亮。整帧 `fullbright` 保持全亮，Momoi 在照明合成后应用最低照度，死亡仍灰化。F8/Tab 切换与探索遮蔽继续生效。此反馈是原生视角亮度的俯视适配，不是带范围和遮挡的局部点光源。

地面、墙面与普通实体以玩家脚下为距离起点。80 个地图单位内维持基础亮度，到 800 单位平滑降至 75%，更远处维持该值。Tab 俯瞰和 F8 切换也使用玩家位置。东西向墙最多降低 8 个亮度单位，南北向墙最多提高 8 个，斜墙按方向过渡，低于 32 的暗部逐渐减小墙向差。

俯视采用 Crispy Doom 的 Doom / Doom II 内置 brightmap 规则，按最终资源的原始调色板索引识别发光像素。灯带、部分地板及拾取物的指定像素显示原色，周围像素仍服从场景照明。在 `LightTest` 中可对照 `LITEBLU1` 蓝色灯带与旁边的普通墙纹。

安装照明版本时请更新完整 Mod ZIP，退出宿主后从新进程启动。表现协议 2 将 player 的两个保留槽用于原始/有效照明，旧协议 1 的内核与新 PCK 会在会话创建前拒绝混配；ABI、demo 协议和 manifest 补丁版本分别管理。原生存档仍绑定内核 DLL 哈希，第二轮复用首轮已验收的内核 DLL，存档仍按 IWAD、PWAD、跳跃规则和内核身份校验。

首轮 RGB 开火照明已通过原生状态、GPU 色空间、四图探索与三条 demo 回归；E1M1、E1M2、MAP01 通关时间分别为 29、98、39 秒，均与清单一致且无死亡。三图各 10 秒移动开火样本约 59–60 FPS。用户于 2026-12-02 确认本轮人工验收通过；此结论限于首轮照明，不代替第二批照明、长期性能或完整 `0.2.0` 目标验收。

第二轮已在 `LightTest` 实图验证 13 个动态光区和灯带遮罩。E1M2 demo 完整回放为 98 秒，DSS E2M2 移动开火 10 秒约 59 FPS。2026-12-03 用户确认两轮基础光照完善通过。

`0.3.0` 将实现火球、爆炸和灯具对周围环境的局部照明、接触阴影与投射阴影、Bloom 泛光，以及模组自定义 brightmap 定义。受伤、拾取、防护服、夜视和无敌的俯视全屏效果也归入该版本。

本轮是开发试玩：普通 ceiling 隐藏，天空背景仍待完善；高台地面、大型装饰和受保护门楣仍可能遮挡。sector 灯光为 RGB 近似，不复刻自定义 COLORMAP 色阶。MF_SHADOW 仍使用暗色轮廓，未复刻 fuzz。地图高度按 tic 离散显示，变化边界同步实体位置；Momoi 无专用死亡动画时静止灰化。复杂制图技巧、复用 sidedef 等尚未声明兼容，解析失败会显示具体错误。自动检查不代替人工操作、声音及 `0.2.0` 俯视目标的完整验收。

可读性版本已通过 Doom E1M2、Doom II MAP01、DSS E2M2/E2M3 的真实窗口同 tic 对照和独立 GPU 检查；切换不改变原生状态。E1M1/MAP01 两条 demo 重跑仍为 29/39 秒，三图各10秒实时样本约60FPS。用户于 2026-11-30 确认本次问题与新增功能均已完成；长期性能与 `0.2.0` 俯视目标的完整验收仍单独跟进。

探索/瞄准版本补充了上述四图的遮蔽、动态墙、同槽覆盖保存/读取及 F8/Tab 检查；三图各10秒移动与鼠标负载样本约60FPS，欠账小于1tic。MouseTest 的窗口转换和原生角数值检查已通过，墙面目标的旧高度投影误差已修正。本轮鼠标偏移及探索功能已获用户完成确认；此前自动样本未复现同高地面持续偏移的证据仍保留，不将人工完成结论改写为已穷尽全部根因或桌面配置。

当前 demo 格式明确限定为 version 109、单人 player 0、无 deathmatch/respawn/fast/nomonsters 的 13 字节头和四字节命令。原生入口预检长度与对齐结束标记，并再次核对内核实际读取的数据；不支持的文件显式拒绝。运行时由 `G_DoPlayDemo/G_ReadDemoTiccmd` 独占玩法命令，禁止现场输入、存读档和重开修补回放。Esc 暂停/继续，F10 返回 ETN，F9 再次进入；返回未结束的回放记为取消。

回归判定使用原生完成边界的 `level_tics / 35` 向下取整秒数，正常 marker 结束且无死亡、目标图时间与工作簿一致才通过。第二轮俯视包已验证 E1M1 29 秒与 MAP01 39 秒，并通过另外 10 条分层抽样的真实宿主 `timedemo` 回归：Doom E1M5、E2M1、E3M6、E4M7、E1M8，Doom II MAP02、MAP17、MAP27、MAP30、MAP31；累计 12/68 条时间匹配、完整读取且无死亡。用户本轮人工验证未发现明显行为问题。加速回归不代替实时性能或音频验收；完整 68 条、实时长稳态性能和 `0.2.0` 俯视目标的完整验收仍待后续完成。独立参考程序的现有 `0.1.0` 命令差分入口未改为 demo 参考模式。

`0.2.x` 使用独立 `user://etndoom_m2/` 缓存与存档目录，复用 `0.1.0` 会话身份/事件 ack/控制服务，单进程仅允许一个活动内核。更新任一包后完整退出重启；不同构建的驻留桥接或内核混配会被拒绝。PCK/ZIP 不包含工作簿、LMP 或商业 WAD。

## Legacy / 历史阶段

M0 与 Stage0 源码继续保留。M0 需要 ABI 1，不能将当前 `build_native.py` 生成的 ABI 2 内核与 M0 桥接混用。Stage0 完整历史回归依赖的部分自制地图已经缺失，不能将其旧命令视为当前完整可运行入口。详细阶段契约、历史命令和验收记录保存在本地知识库。
