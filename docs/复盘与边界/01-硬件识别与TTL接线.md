# 硬件识别与 TTL 接线

## 设备识别

目标设备是 CM201-2，SoC 为 Hi3798MV300H，内存为 1GB，eMMC 约 8GB。串口启动日志中的关键字段是：

```text
CPU: Hi3798Mv300H
DDR Size: 1GB
Reg Name: hi3798m3hdms1_hi3798mv300h_DDR3-1866_1GB_16bitx2_2layers
```

这里的 `H` 是决定 fastboot 选择的关键，不能省略。

## TTL 接线

只接三根线：

| 盒子 | USB-TTL 模块 |
|---|---|
| GND | GND |
| TXD | RXD |
| RXD | TXD |

VCC 不接。USB-TTL 电平使用 3.3V，不能把 5V 直接接入盒子串口。

串口参数：115200、8-N-1、无流控。当前项目实际使用的串口号曾为 COM11，公开文档中不要把 COM 号当成固定值，应以设备管理器为准。

## 安全顺序

1. 盒子断电。
2. 接好 GND、RX、TX，确认 VCC 悬空。
3. USB-TTL 接电脑。
4. 打开串口监听。
5. 最后给盒子上电。
6. 抓到 `Bootrom start` 后再进行下一步。

如果串口完全没有输出，先查供电、GND、TX/RX 交叉关系和测试点接触，不要直接判断为 eMMC 损坏。

## COM 口红线

公开说明只写“确认正确 COM 口”，不要使用他人项目中无关的 COM 号。刷机时，HiTool 左上角的串口终端和烧写功能不能同时占用同一个串口。
