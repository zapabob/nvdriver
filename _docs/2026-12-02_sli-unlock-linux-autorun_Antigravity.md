# 2026-12-02 3D SLIアンロック・自動フォールバック / Linux USB 全自動スクリプト / README刷新 (Antigravity)

## 概要
1. README を刷新し、バナー画像 `docs/assets/nvdriver-banner-kawaii.jpg` を追加 (commit `17daf57`)。
2. 3D SLI の RM コントロール (`0x0000_0210..021d`) を開放。GPU が1枚になったら自動で単一 GPU 構成に戻す (commit `a5d8039`)。
3. Linux 起動後にコマンド1つで「依存導入 → ビルド → ロード → 検証 → ログ保存 → 再起動」まで行うスクリプトを追加 (commit `b5fd2cb`)。
4. `.gitattributes` を追加し、`*.sh` などの改行コードを LF に固定。

## 背景 / 要件
- ユーザー要望: 従来型 3D SLI の構成を返すこと。片方の GPU を外したら単一 GPU 動作に戻ること。
- ユーザー要望: Linux USB でコマンド1つで全工程を自動実行し、終わったら再起動し、ログを残すこと。

## 前提 / 判断
- 3D SLI は `unlock_sli=1` を既定値にした。`unlock_sli=0` にすると、その場で単一 GPU に戻る。
- フォールバックは `GpuTable` の次の3箇所で行う: `remove()`(PCI 取り外し)、`release()`(最後のファイルを閉じたとき)、`set_attached(None)`。
- `0x21c` は 13,324 バイトの引数バッファを直接書き換える。カーネルのスタックフレーム上限 1,024B を守るため、スタックは使わない。
- 再起動は既定で成功時のみ行う。失敗時は `REBOOT_ON_ERROR=1` を指定した場合だけ再起動する。原因調査の邪魔をしないため。
- **geodd03(8×V100 データセンター機)ではこのスクリプトを使わないこと。** AGENTS.md の規則で、エージェントが reboot を実行することは禁止されている。

## 変更ファイル
- `README.md`, `docs/assets/nvdriver-banner-kawaii.jpg`
- `src/nvidia/src/rmapi/client.rs`: SLI 定数、`SystemView::unlock_sli` / `sli_linked_count`、ハンドラ `0x210/0x217/0x21a/0x21c/0x21d`
- `src/nvidia/src/rmapi/system.rs`: `link_sli_device` / `unlink_sli_device` / `reconcile_sli_fallback` / `set_unlock_sli`、テスト2件
- `src/nvidia/src/rmapi/server.rs`: ルートクライアントのディスパッチに SLI ハンドラを登録
- `src/nvidia/kernel/rmapi_node.rs`: FFI `nv_rs_rmapi_set_unlock_sli`
- `kernel-open/nvidia/rmapi_node.c`: `unlock_sli` / `NVreg_UnlockSLI` モジュールパラメータ
- `tools/linux_usb_auto_setup_and_verify.sh`: 全自動スクリプト
- `.gitattributes`

## 実行コマンドと結果
| コマンド | 結果 |
|---|---|
| `cargo fmt --all -- --check` | PASS |
| `cargo clippy --workspace --all-targets -- -D warnings` | PASS (警告 0) |
| `cargo test --workspace` | 945 passed / 0 failed / 124 ignored |
| `bash -n tools/linux_usb_auto_setup_and_verify.sh` (WSL2 Debian 12) | SYNTAX_OK |

## 未検証範囲 / 残リスク
- `.ko` のビルド、`insmod`、実機での SLI リンクはまだ確認していない。Windows ホストでは実行できないため、Linux USB 実機で確認が必要。
- `0x210..0x21d` の応答は純正 580.178.04 と意図的に変えている。マルチ GPU 構成では Unicorn オラクルと一致しない可能性がある。ただし `mock_gv100_diff.py` の RM コントロールオラクルは単一 GPU を前提にしている。
- 3D SLI の AFR/SFR 描画が実際に動くかは、ユーザー空間の OpenGL/Vulkan 実装とディスプレイ構成に左右される。ドライバが返すのは構成の報告とリンク状態の管理だけ。
- `0x212` / `0x213`(Link/Unlink の ioctl)の本体は未配線。リンク状態は `GpuTable::link_sli_device` を通じて管理している。
- CPU が PCIe 3.0 の場合、CPU 直結のリンクは Gen3 が上限になる。ソフトウェアで Gen4 にすることはできない。

## 次のアクション
1. Linux USB で `sudo bash tools/linux_usb_auto_setup_and_verify.sh` を実行し、`reports/linux-usb-autorun-latest.log` を回収する。
2. ログの `LnkCap/LnkSta`、`nvidia-smi topo -p2p rwa`、`unlock_sli` パラメータの値を確認する。
3. 必要なら `0x212/0x213` の ioctl を `link_sli_device` / `unlink_sli_device` に配線する。
