<p align="center">
  <img src="docs/assets/nvdriver-banner-kawaii.jpg" alt="nvdriver — Clean-Room Rust GPU Driver • Unlocked & Fast" width="100%" />
</p>

<h1 align="center">nvdriver</h1>

<p align="center">
  <strong>Clean-room, open-source <code>#![no_std]</code> Rust Linux kernel driver (<code>nvidia_rs.ko</code>) for NVIDIA GPUs</strong><br/>
  Drop-in compatible with unmodified CUDA / PyTorch / NCCL / <code>llama.cpp</code> / <code>nvidia-smi</code> — with artificial software locks removed.
</p>

<p align="center">
  <img alt="Language: Rust no_std" src="https://img.shields.io/badge/Rust-no__std%20Kernel-orange?style=flat-square&logo=rust" />
  <img alt="Architectures: Maxwell to Rubin" src="https://img.shields.io/badge/GPUs-Maxwell%20%E2%86%92%20Rubin-76B900?style=flat-square&logo=nvidia" />
  <img alt="V100 Bandwidth: 8.33 TB/s" src="https://img.shields.io/badge/8x%20V100%20HBM2-8.33%20TB%2Fs%20(+26.2%25)-00C853?style=flat-square" />
  <img alt="RM Controls: 2,096/2,096" src="https://img.shields.io/badge/RM%20Controls-2%2C096%2F2%2C096%20(100%25)-2979FF?style=flat-square" />
  <img alt="Workspace Tests: 945 Passed" src="https://img.shields.io/badge/Rust%20Tests-945%20Passed-00BFA5?style=flat-square" />
</p>

---

## ✨ What is `nvdriver`?

`nvdriver` (`nvidia_rs.ko`) is a clean-room Linux kernel driver written in `#![no_std]` Rust with a minimal C kernel shim. It is built as a **drop-in replacement** for NVIDIA's proprietary Linux kernel driver — running unmodified userspace (`libcuda.so`, `libnvidia-ml.so`, `nvidia-smi`, `libnvidia-encode.so`, `libnvcuvid.so`, PyTorch, cuDNN, NCCL, `llama.cpp`) and unmodified stock companion modules (`nvidia-uvm.ko`, `nvidia-modeset.ko`, `nvidia-drm.ko`) while giving you back full control of the hardware you own.

- **Pure `#![no_std]` Rust Core + Strict Kernel Hygiene:** Passes a `10/10` kernel ABI audit — `0` GOT relocations, `0` SIMD/x87, `0` `memcpy`/`memset`/`memmove`, `0` unwind sections, every stack frame `<= 1,024` bytes.
- **One Driver from Maxwell to Rubin:** Native pre-GSP Rust HALs for Maxwell, Pascal, and Volta alongside modern Turing, Ampere, Hopper, Ada Lovelace, Blackwell (`620.70.06` GSP-RM default, `580` compat), and Rubin (`GR100`).
- **Battle-Tested on 8× Tesla V100-SXM2-32GB (256 GiB VRAM):** 0-diff parity against stock `580.178.04` on 77/77 CUDA Parity Suite checks, 8-GPU PyTorch/cuDNN/NCCL DDP (`59.71 GB/s` BusBW, `max_err = 0.0`), 8-GPU `llama.cpp`, 25.781 Gbps NVLink 2.0, H.264/HEVC NVENC/NVDEC, S3/S4 suspend/resume, and automatic Xid 31 fault recovery with clean module unload.
- **x86_64 & ARM64 / SBC PCIe Support (`ARCH=arm64`):** Builds for `x86_64-unknown-none` and `aarch64-unknown-none` (`-C target-feature=-neon,-fp-armv8`) with explicit non-coherent DMA cache sync for ARM64 PCIe boards (RK3588, Ampere Altra, Apple Silicon Linux).

---

## 🔓 Artificial Restrictions Unlocked

NVIDIA's closed driver enforces software product-tier, chipset, and virtualization locks independently of silicon capability. `nvdriver` intentionally does not reproduce them:

| Unlocked Feature | Default / Flag | What It Unlocks |
| :--- | :--- | :--- |
| **PCIe & Dynamic BAR1 P2P** | `dyn_bar1_p2p=1`, `force_p2p=0x11` (`0x211` for Atomics) | Removes GeForce/Titan/Blackwell chipset & VFIO passthrough P2P blocks; sets `RMDynBar1P2PEnable=1`, `RMDisableFeatureDisablement=1`, `RMForceP2PType=2` |
| **Resizable BAR1** | `enable_resizable_bar=1` | Automatically expands BAR1 to the largest supported PCIe ReBAR aperture with `-ENOSPC` fallback & rollback |
| **V100 HBM2 & P0 Boost** | `v100_hbm_ndiv=82`, `v100_p0_gpc_ndiv=190` *(runtime-writable)* | Raises GV100 HBM2 from `877.5 MHz` → **`1107.0 MHz`** (V100S factory spec, **+26.2%** / `1,041.7 GB/s` per GPU) + dynamic P0 boost (`1290 MHz` all-bin / `1425 MHz` golden-bin) with 16-partition lock verify & rollback |
| **Ada Tensor Core Unlock** | `unlock_ada_tensor=1` *(opt-in)* | Pre-GSP Ada Lovelace (`AD10x` / RTX 40-series) SM Speed-Select FP32-accumulate Tensor Core unlock (`SS0=0x88888888`, `SS1=0x8`, PLM-guarded) |
| **GPUDirect RDMA & `dma-buf`** | Enabled by default | Unlocked `NV50_THIRD_PARTY_P2P` (`0x503c`), native Linux `dma-buf` + `P2PDMA`, and `nvidia_rs_peermem.ko` |
| **3D SLI & Mosaic Framelock** | `unlock_sli=1` *(default, auto-fallback)* | Unlocks multi-GPU 3D SLI config reporting (`0x0000_0210..021d`) + Multi-Head SLI / Mosaic Framelock (`NV30F1`, Quadro gate removed), with automatic single-GPU fallback if a GPU is unplugged/detached |
| **vGPU / SR-IOV / CMP / NVENC** | Enabled by default | No CPUID hypervisor block, no per-CSP PCI ID allowlists, no 20-min/24-hr GRID timers, full compute on CMP `30HX–170HX` & `100-210`, unrestricted NVENC sessions |
| **Unprivileged Profiling & ECC** | `unpriv_profiling=1`, `disable_ecc=0` | Non-root CUPTI / `ncu` / `nsys` (`RMRestrictProfilingToAdminUsers=0`) and zero-reboot dynamic ECC disable without flashing InfoROM |

See **[docs/PARITY_AND_UNLOCKS.md](docs/PARITY_AND_UNLOCKS.md)** and **[reports/nvidia-580-artificial-restrictions-rea.md](reports/nvidia-580-artificial-restrictions-rea.md)** for disassembly-backed details.

---

## ⚡ Performance vs. Proprietary NVIDIA `580.178.04`

### Single-GPU & 2-GPU NVLink Head-to-Head (Tesla V100-SXM2-32GB, Identical VFIO VMs)

| Benchmark | Proprietary `580.178.04` | **`nvdriver` (Default)** | Delta |
| :--- | ---: | ---: | ---: |
| **PyTorch STREAM Triad** (768 MiB) | `821.85 GB/s` | **`1,041.72 GB/s`** | **+26.8% (>1 TB/s!)** |
| **HBM2 D2D Copy** (512 MiB) | `819.01 GB/s` | **`1,013.65 GB/s`** | **+23.8%** |
| **FP16 Tensor Core GEMM** (8192³) | `97.69 TFLOPS` | **`107.17 TFLOPS`** | **+9.7%** |
| **FP32 GEMM** (8192³) | `14.18 TFLOPS` | **`14.37 TFLOPS`** | **+1.3%** |
| **Memory-Bound LayerNorm + GELU** | `2.612 ms` | **`2.126 ms`** | **1.23× faster** |
| **`llama.cpp` Prompt Eval (`pp512`)** | `31,067 tok/s` | **`34,884 tok/s`** | **+12.3%** |
| **Transformer Layer Fwd + Bwd** | `13.245 ms` | **`12.885 ms`** | **+2.7% faster** |
| **CUDA Graph 50-op Replay** | `76.17 µs` | **`80.20 µs`** | **95.0% parity** |
| **PCIe Pinned H2D / D2H** (256 MiB) | `12.39 / 13.16 GB/s` | **`12.40 / 13.16 GB/s`** | **100% parity** |
| **2-GPU NVLink 2.0 `NV2` Bidir / Unidir** | `94.0 / 48.1 GB/s` | **`96.98 / 48.49 GB/s`** | **+3.2% (25.781 Gbps)** |

### Bare-Metal 8× Tesla V100-SXM2-32GB (`geodd03`, 256 GiB VRAM)

| Workload | Measured on `nvidia_rs.ko` |
| :--- | :--- |
| **8× V100 HBM2 STREAM Triad (`1107 MHz`)** | **`8,334.1 GB/s` (`8.33 TB/s`)** aggregate (`1,041.3–1,041.9 GB/s` per GPU) |
| **8-GPU PyTorch/NCCL `AllReduce` (FP16 256 MiB)** | **`59.71 GB/s` BusBW** (`34.12 GB/s` AlgBW, `max_err = 0.0`) |
| **8-GPU PyTorch DDP Transformer (92.4M, FP16 AMP)** | **`497,072 tok/s`** (`970.8 samples/s`, **`275.4 TFLOPS`** eff., `0.0e+00` weight parity) |
| **8-GPU Simultaneous FP16 / FP32 GEMM (`8192³`)** | **`776.14 TFLOPS` FP16 / `103.44 TFLOPS` FP32** aggregate (`1290 MHz`; `106.8 TFLOPS`/GPU @ `1425 MHz`) |
| **8-GPU Layer-Split `llama.cpp` (`-sm layer`, 256 GiB)** | **`30,169.8 tok/s` `pp512`**, **`492.28 tok/s` `tg128`** across all 8 GPUs |

---

## 🧩 Supported GPUs (At a Glance)

| Family | Representative GPUs | Status |
| :--- | :--- | :--- |
| **Volta (`GV100`)** | Tesla V100 PCIe / SXM2 16GB & 32GB, Quadro GV100, Titan V, **CMP 100-210** | **Live physical silicon verified (0-diff)** on 8× V100-SXM2-32GB (`1107 MHz` HBM2 + P0 boost + 25.781 Gbps NVLink 2.0) |
| **Maxwell & Pascal** | GTX 750–1080 Ti, Titan X, Tesla M40/M60/P4/P40/P100 | **Native Rust HALs implemented & Unicorn-verified offline** *(awaiting physical silicon test)* |
| **Turing, Ampere, Hopper, Ada, Blackwell, Rubin** | RTX 20/30/40/50 series, T4, A100, H100/H200, L40S, B100/B200/GB200, GR100, **CMP 30HX–170HX** | **GSP-RM (`620.70.06` / `580`) + MMU V2/V3 HALs wired & verified offline** *(awaiting physical silicon test)* |

Full **43-chip architecture matrix** and workload parity breakdown: **[docs/PARITY_AND_UNLOCKS.md](docs/PARITY_AND_UNLOCKS.md)**.

---

## 🚀 Quick Start

### Prerequisites
- Linux `x86_64` or `arm64` (`aarch64`) with kernel headers (`/lib/modules/$(uname -r)/build`)
- Rust toolchain with `x86_64-unknown-none` (or `aarch64-unknown-none` for ARM64/SBCs) target
- Existing NVIDIA userspace libraries (`libcuda.so`, `nvidia-smi`, etc.)

### Build & Validate
```sh
# Build nvidia_rs.ko and run the 30-step unit, oracle, QEMU guest & kernel-hygiene gate
sh tools/validate_all.sh

# ARM64 / SBC PCIe build (RK3588, Ampere Altra, Apple Silicon Linux)
ARCH=arm64 make modules

# Optional: x86_64 Unicorn binary oracles & companion module bridges
python3 tools/mock_gv100_diff.py
make uvm-bridge && python3 tools/check_uvm_symbol_conformance.py
make modeset-bridge && python3 tools/check_modeset_symbol_conformance.py
```

### Install & Module Options
Run `./install.sh` (supports Secure Boot MOK signing; on Volta `GV100` / Tesla V100 GPUs it also installs pinned [`volta-forever`](https://github.com/nbald/volta-forever) for CUDA 13 compatibility — pass `SKIP_VOLTA_FOREVER=1` to opt out) or configure `/etc/modprobe.d/nvidia_rs.conf`:

```text
options nvidia_rs pci_target=* runtime_engines=1
```

Key tunable parameters:
- `v100_hbm_ndiv=82` *(default, runtime-writable `0644`)* — GV100 / CMP 100-210 HBM2 clock divider (`82` = `1107 MHz` V100S / +26.2%, `80` = `1080 MHz`, `78` = `1053 MHz`, `0` = stock `877.5 MHz`).
- `v100_p0_gpc_ndiv=190` *(default, runtime-writable `0644`, auto-capped to `172` / `1290 MHz` without Level-3 HS voltage scaling)* — GV100 dynamic P0 boost GPC NAFLL divider; adjustable live via `/sys/module/nvidia_rs/parameters/v100_p0_gpc_ndiv`.
- `v100_p0_volt_uv=0` *(default, experimental)* — Optional GV100 LOGIC rail voltage target in µV (clamped to `[800_000, 1_050_000] µV` in `<= 25 mV` steps).
- `unlock_ada_tensor=0` *(opt-in)* — Pre-GSP Ada Lovelace (`AD10x` / RTX 40-series) SM Speed-Select FP32-accumulate Tensor Core unlock.
- `dyn_bar1_p2p=1` *(default)* — Enables Dynamic BAR1 P2P (`RMDynBar1P2PEnable=1` + `RMDisableFeatureDisablement=1` + `RMForceP2PType=2`) in GSP-RM alongside `EnableResizableBar=1`.
- `enable_resizable_bar=1` *(default)* — Automatically expands BAR1 to the largest supported ReBAR aperture.
- `force_p2p=0x11` *(default)* — Enables PCIe P2P Read+Write (`0x211` opts into PCIe P2P Atomics).
- `unlock_sli=1` *(default)* — Enables unlocked multi-GPU 3D SLI config reporting (`0x0000_0210..021d`) with automatic fallback to single-GPU mode when fewer than 2 GPUs remain (`unlock_sli=0` to disable).
- `unpriv_profiling=1` *(default)* — Allows non-root CUPTI / `ncu` / `nsys` hardware performance counters.
- `disable_ecc=0` *(opt-in)* — Zero-reboot dynamic ECC disable toggle across RMAPI, UVM, and GSP-RM.
- `live_pci_irq=1` *(default)* — Storm-guarded hardware MSI-X/PCI IRQ servicing across PFIFO, PGRAPH, PMU, THERM, and HUB/MMU.
- `gsp_abi=620` *(default)* — Selects GSP-RM `620.70.06` framing for Turing–Blackwell–Rubin (`580` for `580.178.04` compat).
- `system_memory_pool_retain_mb=0` *(default)* — Trims cached system-memory pages on client close so `MemAvailable` stays accurate.

### Live `/sys/class/hwmon` Telemetry & Runtime Clock Tuning
Every GPU exposes a native Linux `hwmon` sensor node (`name = nvdriver`) readable by `lm-sensors`, `btop`, `nvtop`, and Prometheus `node_exporter`:

```sh
# Read live per-GPU sensors directly from sysfs (no libnvidia-ml.so required)
for h in /sys/class/hwmon/hwmon*; do
  [ "$(cat "$h/name" 2>/dev/null)" = "nvdriver" ] && \
    echo "$h: $(( $(cat $h/temp1_input)/1000 ))C $(( $(cat $h/power1_average)/1000000 ))W gpc=$(cat $h/gpc_clock_mhz)MHz mem=$(cat $h/mem_clock_mhz)MHz util=$(cat $h/gpu_util_pct)%"
done

# Dynamically tune GV100 GPC NAFLL clock live (takes effect within 1 s, no reload)
echo 160 | sudo tee /sys/module/nvidia_rs/parameters/v100_p0_gpc_ndiv   # 1200 MHz
echo 172 | sudo tee /sys/module/nvidia_rs/parameters/v100_p0_gpc_ndiv   # 1290 MHz
```

### Safe Live Testing in a Disposable VFIO VM
```sh
# Single-GPU CUDA Parity Suite v19 on a VFIO-bound Tesla V100
sudo python3 tools/vm/run_vfio_guest.py --bdf 0000:b3:00.0 --driver rust
```

---

## 🏗️ `580.178.04` Subsystem Parity & Kernel Module Suite

`nvdriver` ships **4 standalone Linux kernel modules** (`nvidia_rs.ko` with integrated UVM, `nvidia_rs_modeset.ko`, `nvidia_rs_drm.ko`, and `nvidia_rs_peermem.ko`) with **100% Linux UVM ioctl parity (`73/73`)**, **2,096/2,096 RM controls dispatched**, and **945 passing Rust workspace unit/oracle tests**:

| Domain | Ported Subsystems (`src/nvidia/src/` & `kernel-open/`) |
| :--- | :--- |
| **Compute, Scheduling & Sync** | `CILP` / `GFXP` preemption (`cilp_preempt.rs`), Persisting L2 `EVICT_LAST` (`l2_cache.rs`), Explicit Sync `dma_fence` timelines `0x00da` (`sync_timeline.rs`), NVIDIA MPS (`UVM_REGISTER_MPS_*`), Async CE VRAM/ECC Scrubber (`mem_scrub.rs`) |
| **Memory, UVM & P2P** | 100% Linux UVM ioctls (`73/73`), Linux HMM / SVA-ATS (`uvm/hmm.rs`), Thrashing/Prefetch heuristics (`uvm/perf_heuristics.rs`), Access Counter Notify Buffer `0xc365`, Native `dma-buf` P2PDMA (`NV_ESC_EXPORT_TO_DMABUF_FD`), `nvidia_rs_peermem.ko` |
| **Telemetry, Debug & Reliability** | HWPM (`0x90cc`/`0xb0cc`/`0xb1cc`/`0xb2cc`) & `cuda-gdb` (`0x83de`/`0x83df`) + 13 `UVM_TOOLS_*` ioctls, SPI/PROM InfoROM (`inforom_spi.rs`), ECC Poison Xid 94/95 containment (`ecc_poison.rs`), RC Watchdog (`rc_watchdog.rs`), FECS Ctxsw Timeout Dump (`ctxsw_dump.rs`), GSP CrashCat decoder (`crashcat.rs`), stock `NVRM: Xid` logs, full `/proc/driver/nvidia/` tree |
| **Power, Thermals & Interconnect** | Full PMU task stack `VFE→THERM→VOLT→CLK→PMGR→PERF` (`pmu_task_stack.rs`), LPWR `GR-PG`/`MSCG`/`ELPG` (`lpwr_pg.rs`), RTD3 & S3 VRAM preservation (`rtd3_pm.rs`), Fan 2.0/3.0 PWM (`fan_cooler.rs`), PCIe Gen1–5 & ASPM (`pcie_bif.rs`), NVLink 2.0 telemetry (`nvlink_telemetry.rs`), NVLink-C2C (`nvlink_c2c.rs`), NVSwitch/NVLS Multicast `0x00fd` (`nvls_multicast.rs`) |
| **Display, Media & Datacenter** | `nvidia_rs_drm.ko` (GEM/PRIME/KMS `/dev/dri/renderD*`), `nvidia_rs_modeset.ko` (`/dev/nvidia-rs-modeset`), EDID/vblank (`display_kms.rs`), DP AUX/DPCD (`dp_aux.rs`), VRR/G-Sync (`vrr_gsync.rs`), Unlocked SLI/Mosaic Framelock (`display_channels.rs`), HDCP 1.x/2.2 (`hdcp.rs`), ACPI NBCI mux (`acpi_nbci.rs`), Video Falcons `NVDEC`/`NVENC`/`SEC2` (`video_falcon.rs`), `OFA`/`NVJPG` (`ofa_nvjpg.rs`), MIG `0xc637`/`0xc638` & IMEX (`mig_fabric.rs`), SR-IOV/vGPU `0xa080`–`0xa084` (`sriov_vgpu.rs`), Live GSP-RM queue/LIBOS/CC (`gsp_live.rs`) |

---

## 📚 Documentation & Repository Layout

- **[docs/PARITY_AND_UNLOCKS.md](docs/PARITY_AND_UNLOCKS.md)** — Full 43-GPU architecture matrix, verified workload & digest parity table, and complete unlock reference.
- **[docs/blog-nvidia-artificial-restrictions.md](docs/blog-nvidia-artificial-restrictions.md)** — Deep-dive write-up on the software locks discovered in NVIDIA's closed driver.
- **[reports/nvidia-580-artificial-restrictions-rea.md](reports/nvidia-580-artificial-restrictions-rea.md)** — Full reverse-engineering notes, disassembly, `.rodata` tables, and struct offsets.
- **[HANDOFF.md](HANDOFF.md)** — Detailed engineering log and verified artifact digests.

```text
.
├── src/nvidia/
│   ├── abi/                  # Stable C/Rust ABI definitions (nv_rs_abi)
│   ├── src/                  # Core #![no_std] Rust driver (nv_rs_core): gpu, mmu, fifo, rmapi, uvm
│   └── kernel/               # Linux kernel FFI & live GV100/GSP bring-up (nv_rs_kernel)
├── kernel-open/
│   ├── nvidia/               # Minimal Linux PCI/chardev/DMA/hwmon/dmabuf C shim -> nvidia_rs.ko
│   ├── nvidia-modeset/       # Standalone /dev/nvidia-rs-modeset module -> nvidia_rs_modeset.ko
│   ├── nvidia-drm/           # Standalone Linux DRM GEM/PRIME/KMS module -> nvidia_rs_drm.ko
│   ├── nvidia-peermem/       # Standalone GPUDirect RDMA peermem bridge -> nvidia_rs_peermem.ko
│   ├── uvm_bridge/           # 76-symbol CONFIG_MODVERSIONS bridge -> nvidia_rs_uvm_bridge.ko
│   └── modeset_bridge/       # nvidia_get_rm_ops bridge -> nvidia_rs_modeset_bridge.ko
├── docs/                     # Parity/unlock tables, technical write-ups & banner assets
├── tools/                    # Validation gate, Unicorn binary oracles, VFIO VM harness & parity suites
├── dkms.conf                 # DKMS packaging for automatic rebuilds across kernel upgrades
└── install.sh                # Installer with Secure Boot MOK signing support
```

---

## ⚠️ Known Limitations & Roadmap

- **GV100 Dynamic V/F Above 1290 MHz:** Raising `NV_THERM_VID0_PWM_1` (`0x20344`, Priv Level 3) above VBIOS boot voltage (`~0.72 V`) for `1425–1530 MHz` across all silicon bins requires full PMU `VFE` + `THERM` + `CLK` + `VOLT` prerequisite bring-up. Until complete, `nvidia_rs.ko` safely caps GPC to `1290 MHz` by default whenever voltage scaling is inactive.
- **Non-Volta & Display-Attached Silicon:** Maxwell, Pascal, and Turing–Blackwell–Rubin GSP-RM/Display HALs are implemented and verified offline (`119/119` `mock_gv100_diff.py` + `19/19` `oracle_gsp_620.py`), but have not yet been validated on physical non-Volta or display-attached GPUs.
- **3D SLI Physical Silicon & Fallback:** Multi-GPU 3D SLI configuration reporting (`0x0000_0210..021d`, `unlock_sli=1`) and automatic single-GPU fallback on unplug/detach are implemented and unit-tested offline alongside unlocked SLI / Mosaic Framelock (`NV30F1`), while physical multi-GPU 3D AFR/SFR rendering still depends on userspace OpenGL/Vulkan/display bridge validation.
- **Discrete PCIe GPUs Only (x86_64 & ARM64):** Tegra integrated SoCs (Jetson Orin / Thor) are not supported.

---

## 💖 Credits & Acknowledgments

- **[arikamidotnet](https://github.com/arikamidotnet)** & **[FBR-ROM/FBR-RAM-Downloader](https://github.com/FBR-ROM/FBR-RAM-Downloader)** (MIT): Live GV100 / Tesla V100 HBM2 memory-clock unlock (`0x98BC98` multicast HBMPLL coefficient programming, `PMC_BOOT_0` canary, PRI-ring write-only safety window, 16-partition lock + readback verification, and 36-bit hardware DRAM cycle-counter metering), along with the upstream research it credits (`cmpunlocker`, `170tune`, `CMP100-210`).
- **[Zagitta/gpu-unlock](https://github.com/Zagitta/gpu-unlock)** & **[JustAResearcher/gpu-unlock-ada](https://github.com/JustAResearcher/gpu-unlock-ada)**: Ada Lovelace (`AD10x`) pre-GSP SM Speed-Select (`SS0`/`SS1`) FP32-accumulate Tensor Core unlock research.
- **[Cinderella-Man/geforce-dynbar1-p2p](https://github.com/Cinderella-Man/geforce-dynbar1-p2p)** & **[tinygrad/open-gpu-kernel-modules](https://github.com/tinygrad/open-gpu-kernel-modules)**: Consumer GeForce Dynamic BAR1 P2P (`RMDynBar1P2PEnable`) & P2P unlock research.
- **[us4us/nvidia-open-gpu-kernel-modules](https://github.com/us4us/nvidia-open-gpu-kernel-modules)** & **[scottjg/nvidia-armsbc](https://github.com/scottjg/nvidia-armsbc)**: Mainline Linux `dma-buf` / P2PDMA export and non-coherent ARM64 SBC PCIe support inspiration.

---

## ⭐ Star History

<a href="https://www.star-history.com/#QuixiAI/nvdriver&Date">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=QuixiAI/nvdriver&type=Date&theme=dark" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=QuixiAI/nvdriver&type=Date" />
   <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=QuixiAI/nvdriver&type=Date" />
 </picture>
</a>
