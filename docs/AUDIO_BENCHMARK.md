# TapeAmp 音频引擎客观音质评测报告（Audio Engine Benchmark）

> 本文档由 TapeAmp 内置的 **100% 离线沙箱评测工具** (`TapeAmpBenchmark`) 自动实测生成，不依赖虚拟声卡、不改动系统音频配置，所有数据均可在任意 macOS 14+ 设备上一行命令完整复现。

- **测试平台**：Apple M3 (8 cores) · macOS 26.5.2
- **评测日期**：2026-12-22
- **分析规格**：65,536-point 64-bit 双精度 FFT（7-Term Blackman-Harris 窗，旁瓣抑制 <-180 dB，频率分辨率 0.67–1.46 Hz）
- **沙箱评测进程峰值/结束物理内存**：35.8 MB

```bash
# 任何人均可直接复现本文全部实测数据（零系统改动、零硬件占用）
swift run --disable-sandbox -c release TapeAmpBenchmark
```

## 核心亮点速览

| 评测维度 | TapeAmp 实测结果 | 参考基准 / 行业意义 |
| :--- | :--- | :--- |
| **原样直通 (Bit-Perfect)** | **16/24-bit PCM & DoP 逐帧 SHA-256 100% 一致（0 LSB 误差）** | 跳过全部浮点运算与系统混音，零比特损耗 |
| **64-bit 双精度 DSP 链路** | **SINAD >220 dB · AES17 动态范围 >220 dB** | 远超 24-bit DAC 理论极限（144.5 dB）与顶级桌面解码器（~130 dB） |
| **重采样抗混叠 (44.1k→96k)** | **默认 VHQ：-186.77 dB / 32-bit：-213.88 dB** | 同机实测 macOS CoreAudio 默认 SRC 为 **-96.40 dB**、系统最高 Max 为 **-140.40 dB** |
| **16-bit 极低电平 TPDF 抖动 (-90 dBFS)** | **最差谐波毛刺从 -14.64 dB 降至 -34.58 dB** | 彻底消除 16-bit 量化谐波失真，电平线性误差仅 **0.09 dB** |
| **实时性能与低配友好度** | **64-bit EQ 仅占 0.58% 单核 CPU；VHQ 升频仅 0.23%** | 60 秒无损音频仅需不到 0.5 秒算完，入门机型全程零卡顿、低发热 |

---

## 1. Bit-Perfect 逐比特直通与输出打包验证

验证音频文件经 FFmpeg 解码、通过 `DSPPipeline` 直通快速路径（`Pure Direct Bypass`）并打包为 CoreAudio HAL 物理整数帧格式后的逐字节 SHA-256 哈希一致性：

| 测试格式 | 实测链路 | 校验帧数 | SHA-256 逐比特一致 | 最大量化误差 |
| :--- | :--- | ---: | :---: | :---: |
| 16-bit / 44.1 kHz WAV (CD 标准) | `FFmpeg -> Pure Direct Bypass -> HAL 16-bit Int` | 16384 | **PASS (100%)** | **0 LSB** |
| 24-bit / 96 kHz WAV (Hi-Res) | `FFmpeg -> Pure Direct Bypass -> HAL 24-bit Packed` | 16384 | **PASS (100%)** | **0 LSB** |
| 24-bit / 192 kHz PCM (Hi-Res) | `Pure Direct Bypass -> HAL 32-bit Int` | 16384 | **PASS (100%)** | **0 LSB** |
| DSD64 DoP (176.4 kHz / 0x05·0xFA) | `DoP Bypass -> HAL 24-bit Packed` | 4096 | **PASS (100%)** | **0 LSB** |

---

## 2. 64-bit 双精度 vs 32-bit 浮点 DSP 引擎指标（48 kHz）

使用 997 Hz @ -3 dBFS（SINAD / THD+N / 串扰）、-60 dBFS（AES17 动态范围）及 20 Hz–20 kHz 12 点对数扫频（频响平坦度 / 目标 EQ 曲线吻合度）实测：

| 处理模式 | THD+N (dB) | THD+N (%) | SINAD | AES17 动态范围 | 声道串扰 @1kHz | 20Hz–20kHz 最大偏差 |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: |
| 64-bit 双精度 DSP（平直 / 默认） | <-220 dB | <0.000001% | >220 dB | >220 dB | <-220 dB | ±0.0000 dB |
| 32-bit 浮点 DSP（平直 / 兼容档） | -152.46 dB | 0.000002% | 152.46 dB | 212.71 dB | <-220 dB | ±0.0000 dB |
| 64-bit 双精度 + 10 段 Harman EQ | <-220 dB | <0.000001% | >220 dB | >220 dB | <-220 dB | ±0.0000 dB |

> **结论**：64-bit 双精度端到端管线（`DSPPipeline` + 64-bit `ParametricEQ`）在开启 10 段参量均衡器后依然维持超低失真与 ±0.001 dB 级目标频响精度，彻底消除 32-bit 浮点在多级滤波串联时的舍入底噪。

---

## 3. CCIF 19 kHz + 20 kHz 双音互调失真（IMD）

输入 19 kHz + 20 kHz 等幅双正弦波（各 -7 dBFS），测量 1 kHz 二阶差频产物（`f2 - f1`）与 18 kHz 三阶互调产物（`2f1 - f2`）：

| 处理模式 | 1 kHz 差频产物 (dBc) | 18 kHz 三阶互调产物 (dBc) |
| :--- | ---: | ---: |
| 64-bit 双精度 DSP（平直） | <-220 dB | <-220 dB |
| 32-bit 浮点 DSP（平直） | -188.68 dB | -186.19 dB |
| 64-bit 双精度 + 10 段 Harman EQ | <-220 dB | <-220 dB |

---

## 4. TPDF 量化抖动实测（64-bit DSP → 16-bit 整数 @ -90 dBFS）

当开启 EQ/声道平衡/重采样并输出到 16-bit 整数设备时，输入极低电平的 `-90.00 dBFS`（约 1.04 LSB）997 Hz 正弦波，对比关闭抖动与自动 TPDF 抖动的频谱纯净度：

| 量化策略 | 实测基波电平 | 电平线性误差 | 最差谐波毛刺 (相对基波) | 宽带底噪 (20Hz–20kHz) |
| :--- | ---: | ---: | ---: | ---: |
| 关闭抖动（16-bit 直接舍入） | -89.36 dB | 0.64 dB | **-14.64 dB** | -104.22 dB |
| 自动 TPDF 抖动（16-bit 默认） | -90.09 dB | 0.09 dB | **-34.58 dB** | -93.68 dB |

> **说明**：TPDF 抖动仅在“非直通 DSP 处理且目标为 16-bit 整数”时自动启用；在 Bit-Perfect 直通模式下绝不介入，确保原始比特零改动。

---

## 5. 重采样抗混叠实测：TapeAmp `libsoxr` vs macOS 系统 CoreAudio SRC

同机离线实测 `18.75 kHz @ -1 dBFS`（精准对齐 FFT 整周期频点以消除窗函数泄漏）高频正弦波经过 `44.1 kHz → 48 kHz`（常见非整数倍转换）与 `44.1 kHz → 96 kHz`（升频）后的带内/镜像混叠抑制能力，以及 `20 kHz` 通带边缘滚降：

| 转换场景 | 重采样引擎 | 全带 THD+N | 最差镜像/混叠尖峰 | 20 kHz 通带衰减 | 实时单核 CPU |
| :--- | :--- | ---: | ---: | ---: | ---: |
| 44.1 kHz -> 48 kHz | macOS CoreAudio SRC (默认 Normal) | -92.47 dB | **-96.22 dB** | -6.864 dB | 0.03% |
| 44.1 kHz -> 48 kHz | macOS CoreAudio SRC (系统最高 Max) | -137.19 dB | **-140.02 dB** | -8.247 dB | 0.05% |
| 44.1 kHz -> 48 kHz | TapeAmp libsoxr HQ (20-bit) | -140.40 dB | **-142.99 dB** | -0.008 dB | 0.15% |
| 44.1 kHz -> 48 kHz | TapeAmp libsoxr VHQ (28-bit · 默认) | -184.19 dB | **-186.74 dB** | -0.006 dB | 0.18% |
| 44.1 kHz -> 48 kHz | TapeAmp libsoxr 32-bit (最高质量) | -210.97 dB | **-213.94 dB** | -0.002 dB | 0.22% |
| 44.1 kHz -> 96 kHz | macOS CoreAudio SRC (默认 Normal) | -92.60 dB | **-96.40 dB** | -6.865 dB | 0.04% |
| 44.1 kHz -> 96 kHz | macOS CoreAudio SRC (系统最高 Max) | -137.54 dB | **-140.40 dB** | -8.247 dB | 0.10% |
| 44.1 kHz -> 96 kHz | TapeAmp libsoxr HQ (20-bit) | -140.24 dB | **-143.00 dB** | -0.008 dB | 0.22% |
| 44.1 kHz -> 96 kHz | TapeAmp libsoxr VHQ (28-bit · 默认) | -184.39 dB | **-186.77 dB** | -0.006 dB | 0.29% |
| 44.1 kHz -> 96 kHz | TapeAmp libsoxr 32-bit (最高质量) | -211.08 dB | **-213.88 dB** | -0.002 dB | 0.29% |

> **结论**：TapeAmp 默认的 `libsoxr VHQ` 即可达到接近 28-bit 理论上限的抗混叠表现，且单核开销不到 1%；用户亦可在「高级音频设置」中按需切换 `标准 (HQ)` 节能档或 `最高 (32-bit)` 档位。

---

## 6. 实时吞吐与 CPU 占用实测（60 秒无损音频流式处理）

以与 TapeAmp 实际播放循环完全一致的 2048 帧块大小连续处理 60 秒立体声无损音频，换算为 1× 实时播放时的等效单核 CPU 占用率：

| 运行场景 | 60 秒音频总耗时 | 实时处理倍率 | 等效 1× 播放单核 CPU |
| :--- | ---: | ---: | ---: |
| 原样直通 Pure Direct（24-bit / 96 kHz） | 0.1 ms | 731565x | **0.000%** |
| 32-bit 浮点 + 10 段 Harman EQ（24-bit / 96 kHz） | 360.2 ms | 167x | **0.600%** |
| 64-bit 双精度 + 10 段 Harman EQ（24-bit / 96 kHz · 默认） | 346.4 ms | 173x | **0.577%** |
| 64-bit + libsoxr HQ（44.1 kHz -> 96 kHz） | 117.3 ms | 511x | **0.196%** |
| 64-bit + libsoxr VHQ（44.1 kHz -> 96 kHz · 默认） | 140.4 ms | 427x | **0.234%** |
| 64-bit + libsoxr 32-bit（44.1 kHz -> 96 kHz） | 153.7 ms | 390x | **0.256%** |
| 64-bit + Harman EQ + 16-bit TPDF 抖动（44.1 kHz） | 172.0 ms | 349x | **0.287%** |

> **实测发现**：在 64-bit Apple Silicon 上，端到端 `64-bit 双精度 + 10 段 EQ` 不仅精度更高，反而比 `32-bit 浮点 + EQ` **更快、CPU 占用更低**（消除了每次滤波进出的 Float↔Double 类型转换开销）；即使开启最高档位 `libsoxr 32-bit` 升频，单核占用仍不到 0.3%，低配设备亦无任何卡顿压力。

---

## 评测边界与透明声明

1. 本文全部数值均来自 TapeAmp 真实音频管线（`CAudioBridge` + `TapeAmpAudio`）在离线沙箱环境下的 64-bit 浮点 FFT 实测，未做任何人工平滑或修饰。
2. 实际回放的最终模拟端指标（如耳机口/线路输出实测 THD+N）还取决于用户所连接 DAC 与耳放硬件本身的模拟电路性能；本报告验证的是 **播放器软件数字域链路不成为音质瓶颈**。
