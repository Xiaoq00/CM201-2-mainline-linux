# USB/驱动版内核 重启后一键验证脚本（2026-12-16）
# 用法：pwsh -File USB验证.ps1
$env:Path='C:\Windows\System32;C:\Windows;C:\Windows\System32\Wbem;C:\Windows\System32\OpenSSH;C:\Program Files\PowerShell\7'
$sshArgs=@('-i','<WORK_DIR>\id_box','-o','StrictHostKeyChecking=no','-o','UserKnownHostsFile=<WORK_DIR>\known_hosts','-o','BatchMode=yes','-o','ConnectTimeout=15','root@192.168.1.123')

$cmd = @'
echo ===1内核版本===
uname -a
echo ===2CPU与内存===
nproc; free -m | head -2
echo ===3USB设备===
ls /sys/bus/usb/devices/ 2>/dev/null
for d in /sys/bus/usb/devices/*/product; do cat "$d" 2>/dev/null; done
echo ===4USB相关dmesg===
dmesg | grep -iE "usb|phy|ehci|ohci" | grep -v usbcore | tail -25
echo ===5WiFi===
ls /sys/class/net/
dmesg | grep -iE "rtw|wlan|mmc2" | tail -10
echo ===6红外===
ls /dev/lirc* /sys/class/rc/ 2>/dev/null
dmesg | grep -i "hix5hd2\|ir@" | tail -5
echo ===7温度===
for z in /sys/class/thermal/thermal_zone*; do echo "$z: $(cat $z/type 2>/dev/null) $(cat $z/temp 2>/dev/null)"; done
echo ===8 deferred probe 残留===
cat /sys/kernel/debug/devices_deferred 2>/dev/null | head -15
echo ===9存储设备===
ls /dev/sd* 2>/dev/null; lsblk -o NAME,SIZE,TYPE,MOUNTPOINT 2>/dev/null | head -25
'@

for ($i=1; $i -le 5; $i++) {
    $out = ssh @sshArgs $cmd 2>&1
    $joined = $out -join "`n"
    if ($joined -notmatch 'timed out|refused|No route') { break }
    Write-Host "第 $i 次连接失败，10 秒后重试..."
    Start-Sleep -Seconds 10
}
$out
$log = Join-Path $PSScriptRoot ("USB验证结果_{0}.txt" -f (Get-Date -Format 'yyyyMMdd_HHmmss'))
$out | Out-File -FilePath $log -Encoding utf8
Write-Host "`n结果已存：$log"