# Oray X1 Pro 大功率固件 内置 HONK

适用于 Oray X1 Pro 的 ImmortalWrt 25.12-SNAPSHOT HONK（2026-11-21，内核 6.12.116，MediaTek MTWiFi）。

## 固件版本

| 镜像文件名后缀 | 实机验证的覆盖范围 |
| --- | --- |
| `5g-ch64-28dbm` | 5 GHz 信道 64 的 OFDM 6、9、12、18 Mbps，28 dBm |
| `5g-ch64-30dbm` | 5 GHz 信道 64 的相同 OFDM 速率，30 dBm |
| `dual-30dbm` | 2.4 GHz 信道 3 的四个 CCK 速率和 5 GHz 信道 64 的四个低速 OFDM 档均为 30 dBm |
| `dual-33dbm` | 相同的双频速率档均为 33 dBm |

实机验证使用了 OverlayFS 覆盖和驱动诊断。sysupgrade 镜像通过离线解包和校验，尚未实机刷入。驱动读数尚未经射频仪表测量。镜像在 [firmware/](firmware/) 目录。克隆仓库后，在仓库根目录运行 `(cd firmware && sha256sum -c ../SHA256SUMS)` 验证全部镜像。

## 功率如何改变

设备从板载 Factory 分区读取 EEPROM 射频校准。测试时 `TxPower=100`，百分比降功率、SKU 功率限制和波束成形功率回退均关闭。基线为 2.4 GHz 信道 3 的 CCK 四档 22 dBm，以及 5 GHz 信道 64 的低速 OFDM 四档 21.5 dBm。`iwconfig` 显示整数管理帧功率，所以后者显示 21 dBm。

覆盖文件在 MTWiFi 的 `ifup()` 中核对设备型号、AP 接口和当前频率，再调用驱动已有的 `TxPowerBoostCtrl`。偏移步长为 0.5 dB。双频 33 dBm 版对 CCK 1、2、5.5、11 Mbps 各加 22 个单位，对 OFDM 6、9、12、18 Mbps 各加 23 个单位。

| 目标（dBm） | 2.4 GHz CCK 偏移（0.5 dB/单位） | 5 GHz OFDM 偏移（0.5 dB/单位） |
| --- | ---: | ---: |
| 28 | — | 13 |
| 30 | 16（双频版） | 17 |
| 33 | 22 | 23 |

## OverlayFS 安装

`overlay/driver.uc` 是双频 33 dBm 版的覆盖文件。`txpower-overlay.patch` 是相对原版 HONK 的差异。通过有线 LAN 管理路由器，将 `overlay/driver.uc` 上传到路由器的 `/tmp/x1pro-driver.uc`，再执行以下命令。

```sh
dest=/usr/share/ucode/mtwifi/driver.uc
test "$(cat /tmp/sysinfo/board_name)" = oray,x1-pro || exit 1
echo '50446f788cce69e88d01f567738dc8ace981b8eda6b988abad5e61f0ef4cc478  /rom/usr/share/ucode/mtwifi/driver.uc' | sha256sum -c - || exit 1
echo '1c8229dc555565fa612f6fcf24d25d7fcffa575eccf5f7a74d4953dc5bc1ed1d  /tmp/x1pro-driver.uc' | sha256sum -c - || exit 1
ucode -e 'import { ifup } from "/tmp/x1pro-driver.uc";' || exit 1
if [ ! -e "$dest.pre-txpower" ]; then
    cp -p "$dest" "$dest.pre-txpower" || exit 1
fi
cp /tmp/x1pro-driver.uc "$dest.new" && chmod 0644 "$dest.new" &&
    mv "$dest.new" "$dest" || exit 1
wifi reload
```

2.4 GHz AP 位于信道 3、5 GHz AP 位于信道 64 时，相应覆盖才会在接口启动时应用。若使用自动信道，查看实际工作频率。以下诊断中 `066` 对应 33 dBm。

```sh
for radio in ra0 rax0; do
    iwconfig "$radio" | grep -E 'Frequency|Tx-Power'
    iwpriv "$radio" set TxPowerInfo=2
done
dmesg | grep -E 'band_idx:[01] pwr:|\[CCK_(01|02|05|11)M\]|\[OFDM_(06|09|12|18)M\]' | tail -18
```

## 回退

复制 `driver.uc.pre-txpower` 回 `/usr/share/ucode/mtwifi/driver.uc`，然后重启以清除芯片运行时偏移。若底层仍是原版 HONK，也可以从 `/rom/usr/share/ucode/mtwifi/driver.uc` 恢复。刷入改包镜像后，使用覆盖前的备份或原版镜像回退。

5.8 GHz 160 MHz 试验已取消，本项目的镜像只包含发射功率覆盖。

## 许可证

覆盖脚本和补丁沿用原文件的 `GPL-2.0-or-later`，见 [GPL v2 正文](LICENSE)。固件内的各组件沿用各自的原许可证。
