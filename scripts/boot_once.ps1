<#
  boot_once.ps1 —— CM201-2 (Hi3798MV310) 内存引导一键脚本
  用途：抓到原厂 U-Boot 后，把 Image / DTB / l-loader 全部塞进内存，跳 64 位，再盲打 booti。

  前置：
    1. 串口线接好（盒子 TX -> CH340 RX），COM 口默认 COM4
    2. tftp 目录里要有 l-loader.bin / Image / hi3798mv300-tvbox.dtb
    3. 盒子断电重启（或 adb reboot）

  用法：
    pwsh -File boot_once.ps1                      # 默认 COM4，只在已到 U-Boot 提示符时用
    pwsh -File boot_once.ps1 -CatchBoot $true     # 盒子正在重启，先狂发 Ctrl+C 抢窗口
    pwsh -File boot_once.ps1 -SkipLloader $true   # 已经在 64 位 U-Boot 里，只发 booti
#>
param(
    [string]$Port      = 'COM4',
    [int]$Baud         = 115200,
    [string]$Root      = 'D:\封存代码\备份\U盘固件_机顶盒\刷机现场_2026-12-12',
    [string]$BoxIp     = '192.168.1.10',
    [string]$ServerIp  = '192.168.1.146',
    [string]$PcMac     = '<MAC>',
    [bool]$CatchBoot   = $false,
    [bool]$SkipLloader = $false,
    [int]$CatchSeconds = 90
)

$ErrorActionPreference = 'Continue'
$stamp = Get-Date -Format 'HHmmss'
$log   = Join-Path $Root "logs\boot_$stamp.log"
$cmdFile = Join-Path $Root 'logs\uart_cmd.txt'
New-Item -ItemType Directory -Path (Join-Path $Root 'logs') -Force | Out-Null

function Say($m) {
    $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $m
    Write-Host $line
    Add-Content -LiteralPath $log -Value $line -Encoding UTF8
}

function Send($text) {
    Say "TX: $text"
    Set-Content -LiteralPath $cmdFile -Value ("text:" + $text) -Encoding ASCII
    Start-Sleep -Milliseconds 250
}

# ---------- 0. 检查素材 ----------
$need = @('l-loader.bin','Image','hi3798mv300-tvbox.dtb')
foreach ($f in $need) {
    $p = Join-Path (Join-Path $Root 'tftp') $f
    if (Test-Path $p) { Say ("素材 OK: {0} ({1:N0} 字节)" -f $f, (Get-Item $p).Length) }
    else               { Say "!! 缺素材: $f  —— 先把产物拷到 tftp 目录"; }
}

# ---------- 1. 清理旧进程 ----------
Get-CimInstance Win32_Process -Filter "Name='pwsh.exe'" | Where-Object {
    $_.CommandLine -like '*uart_bridge*' -or $_.CommandLine -like '*uart_spam*'
} | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep -Milliseconds 700

# ---------- 2. TFTP 服务 ----------
$tftpRunning = Get-CimInstance Win32_Process -Filter "Name='python.exe'" | Where-Object { $_.CommandLine -like '*tftpd_logged*' }
if (-not $tftpRunning) {
    Say '启动 TFTP 服务…'
    Start-Process pwsh -ArgumentList '-NoProfile','-File',("`"{0}`"" -f (Join-Path $Root 'tools\tftpd_logged.py')) -WindowStyle Hidden
    Start-Sleep -Seconds 2
} else { Say 'TFTP 已在跑' }

# ---------- 3. 串口桥 ----------
Say "启动串口桥 $Port @ $Baud"
Remove-Item -LiteralPath $cmdFile -Force -ErrorAction SilentlyContinue
$bridge = Start-Process pwsh -ArgumentList '-NoProfile','-File',("`"{0}`"" -f (Join-Path $Root 'uart_bridge.ps1')),
          '-Port',$Port,'-Log',("`"{0}`"" -f $log),'-Cmd',("`"{0}`"" -f $cmdFile) -WindowStyle Hidden -PassThru
Start-Sleep -Seconds 2
Say "串口桥 PID=$($bridge.Id)"

# ---------- 4. 抢 U-Boot 窗口 ----------
if ($CatchBoot) {
    Say "连发 Ctrl+C 抢引导窗口（$CatchSeconds 秒）…"
    $spam = Start-Process pwsh -ArgumentList '-NoProfile','-File',("`"{0}`"" -f (Join-Path $Root 'uart_spam.ps1')),
            '-Cmd',("`"{0}`"" -f $cmdFile),'-Seconds',$CatchSeconds,'-IntervalMs','100' -WindowStyle Hidden -PassThru
    Start-Sleep -Seconds $CatchSeconds
    Stop-Process -Id $spam.Id -Force -ErrorAction SilentlyContinue
    Say '窗口期结束，探测是否停在 fastboot#'
    Send "version"
    Start-Sleep -Seconds 2
}

# ---------- 5. 塞内存 ----------
if (-not $SkipLloader) {
    Send "setenv ipaddr $BoxIp"
    Send "setenv serverip $ServerIp"
    Say '开始 TFTP 灌内存（Image 约 54MB，可能要几十秒）'
    Send "tftp 0x10000000 Image"
    Start-Sleep -Seconds 45
    Send "tftp 0x0f000000 hi3798mv300-tvbox.dtb"
    Start-Sleep -Seconds 5
    Send "tftp 0x02000000 l-loader.bin"
    Start-Sleep -Seconds 8
    Send "go 0x0203F000"
    Say '已发出 go，等 8 秒让 BL1/BL2/BL31 起来'
    Start-Sleep -Seconds 8
}

# ---------- 6. 盲打 booti ----------
$bootargs = "earlycon=pl011,mmio32,0xf8b00000 console=ttyAMA0,115200n8 nokaslr ignore_loglevel " +
            "netconsole=6666@$BoxIp/eth0,6666@$ServerIp/$PcMac"
Send ("setenv bootargs `"$bootargs`"")
Send "booti 0x10000000 - 0x0f000000"

Say '已发出 booti。接下来盯串口日志；若网卡能起来，同时收 UDP 6666。'
Say "日志文件: $log"
