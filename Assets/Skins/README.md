# TapeAmp 复古硬件皮肤底图资源目录 (`Assets/Skins/`)

所有复古硬件皮肤均采用 **「高清静态底图 + 局部动态层 + 顶层玻璃反光与隐形热区」** 的三明治渲染架构，每款皮肤完全独立维护自己的归一化坐标（`0.0 ... 1.0`）。

## 已内置的高清无标透明底图清单

| 皮肤视图 | 底图文件名 | 尺寸 / 纵横比 |
| :--- | :--- | :--- |
| `WalkmanHDPlateView.swift` (银蓝日间) | `skin_walkman_day_shell.png` | `669 × 702` (`0.9530` · 镂空磁带窗) |
| `WalkmanHDPlateView.swift` (黑金夜间) | `skin_walkman_night_shell.png` | `669 × 702` (`0.9530` · 逐像素锁定) |
| `IPodClassicDeckView.swift` (阳极银日间) | `skin_ipod_classic_silver_shell.png` | `584 × 974` (`0.5996`) |
| `IPodClassicDeckView.swift` (曜石黑夜间) | `skin_ipod_classic_black_shell.png` | `584 × 974` (`0.5996` · 逐像素锁定) |
| `IPodNanoDeckView.swift` (电光湖蓝) | `skin_ipod_nano_blue_shell.png` | `364 × 922` (`0.3948`) |
| `IPodShuffleDeckView.swift` (金属银方块) | `skin_ipod_shuffle_silver_shell.png` | `580 × 553` (`1.0488`) |
| `GBCAtomicPurpleView.swift` | `skin_gbc_atomic_purple_shell.png` | `603 × 1001` (`0.6024`) |
| `GBPocketGreenView.swift` | `skin_gb_pocket_green_shell.png` | `576 × 942` (`0.6115`) |
| `GBDMG01View.swift` | `skin_gb_dmg01_shell.png` | `652 × 1088` (`0.5993`) |
| `CDMujiDeckView.swift` (MUJI CPD-4) | `skin_cd_muji_shell.png` | `718 × 738` (`0.9729`) |
| `CDDiscmanDeckView.swift` (Discman) | `skin_cd_discman_shell.png` | `703 × 849` (`0.8280`) |
| `CD100DeckView.swift` (1982 CD100) | `skin_cd_100_shell.png` | `870 × 654` (`1.3303`) |

## 热替换与坐标校准工作流

1. 将任意高清透明背景 PNG 底图覆盖放入本目录（重新运行 `scripts/package_app.sh` 自动打包进 `Contents/Resources/Skins/`），或直接放入运行时热替换目录：`~/Library/Application Support/TapeAmp/Skins/<文件名>.png`。
2. 在 TapeAmp 中切换到对应硬件皮肤，按快捷键 **`⌥⌘D`** 或点击顶部 **`校准`** 按钮开启 **坐标校准 Debug 模式**：
   - 可点击 **`导入 PNG 底图…`** 直接选择本地高清图并即时热预览，无需重新编译；
   - 画面上会高亮画出屏幕（绿框）、指示灯/转盘中心（琥珀十字）、卡带槽（青色虚线框）与全部按键热区（红框），并实时显示指针归一化 `(x, y)` 坐标；
   - 直接拖动线框对齐后，点击 **`复制 Swift 坐标`** 即可粘贴回对应皮肤的 `Layout` 常量永久固化。
