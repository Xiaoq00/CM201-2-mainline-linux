# CM201-2 一键救砖（Hi3798MV300H）
# 用法：右键“使用 PowerShell 运行”，或在 pwsh 里执行：
#   .\救砖_一键恢复.ps1
#   .\救砖_一键恢复.ps1 -Port COM4 -Retries 3
# 过程：自动起 TFTP → 连发 Ctrl+C 抓原厂 fastboot → 校验并刷回内核/DTB → 启动
# 你只需要：在提示时给盒子断电 10 秒再上电（每次重试都要一次）。

param(
    [string]$Port = 'COM4',
    [string]$ServerIp = '192.168.1.146',
    [string]$BoxIp = '192.168.1.201',
    [int]$Retries = 2
)

$ErrorActionPreference = 'Continue'
$root = $PSScriptRoot
$log  = Join-Path $root ('救砖_' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '.log')

function Say($m) {
    $t = Get-Date -Format 'HH:mm:ss'
    $line = "[$t] $m"
    Write-Host $line
    Add-Content -LiteralPath $log -Value $line -Encoding utf8
}

Say "=== CM201-2 救砖开始 ==="
Say "端口=$Port  PC=$ServerIp  盒子=$BoxIp"

# 0. 环境自检
$py = (Get-Command python -ErrorAction SilentlyContinue).Source
if (-not $py) { $py = 'C:\Program Files\Python312\python.exe' }
if (-not (Test-Path $py)) { Say "失败：找不到 python"; exit 1 }

foreach ($f in @('kernel_snapshot.bin', 'dtb_snapshot.bin', 'tftpd.py', 'fb_rescue.py')) {
    if (-not (Test-Path (Join-Path $root $f))) { Say "失败：缺少文件 $f（应在 $root）"; exit 1 }
}
Say "文件齐全"

# 1. 清掉占着串口的旧脚本
Get-CimInstance Win32_Process -Filter "Name='python.exe'" |
    Where-Object { $_.CommandLine -match 'fb_catch2|fb_script|fb_boot|record_serial|fb_rescue|shell_send|rescue72' } |
    ForEach-Object { Say ("结束旧进程 PID=" + $_.ProcessId); Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep -Seconds 1

# 2. 起 TFTP（已在跑就不重复起）
$tftp = Get-CimInstance Win32_Process -Filter "Name='python.exe'" |
        Where-Object { $_.CommandLine -match 'tftpd' }
if (-not $tftp) {
    Say "启动 TFTP 服务（根目录 $root，UDP 69）"
    Start-Process -FilePath $py -ArgumentList @((Join-Path $root 'tftpd.py'), $root) -WindowStyle Hidden `
        -RedirectStandardOutput (Join-Path $root 'tftpd_out.log') -RedirectStandardError (Join-Path $root 'tftpd_err.log')
    Start-Sleep -Seconds 3
} else {
    Say "TFTP 已在运行"
}

# 3. 防火墙提示（UDP 69 入站要放行）
$rule = Get-NetFirewallRule -DisplayName 'CM201 TFTP 69' -ErrorAction SilentlyContinue
if (-not $rule) {
    Say "提示：若 ping 通但 tftp 超时，请用管理员权限执行一次："
    Say "  New-NetFirewallRule -DisplayName 'CM201 TFTP 69' -Direction Inbound -Protocol UDP -LocalPort 69 -Action Allow"
}

# 4. 尝试救砖
for ($i = 1; $i -le $Retries; $i++) {
    Say "第 $i/$Retries 次尝试：请现在给盒子的电源断电，等约 10 秒再上电（上电后不用操作）"
    $args = @((Join-Path $root 'fb_rescue.py'), $Port, '--ip', $BoxIp, '--server', $ServerIp)
    & $py @args 2>&1 | ForEach-Object {
        Write-Host $_
        Add-Content -LiteralPath $log -Value $_ -Encoding utf8
    }
    $code = $LASTEXITCODE
    Say "退出码 = $code"
    if ($code -eq 0) { Say "=== 救砖成功，盒子已启动 ==="; Say "日志：$log"; exit 0 }
    if ($code -in 2, 3, 4) { Say "本轮没抓到/没连上，重试" ; continue }
    Say "本轮中止（校验或写盘问题），停止重试，避免反复折腾硬件"
    break
}

Say "=== 未成功，日志：$log ==="
exit 1